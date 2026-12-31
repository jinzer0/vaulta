//! KDBX XML: the element tree and the model reader and writer.

pub(crate) mod fast;
pub(crate) mod read;
pub(crate) mod tree;
pub(crate) mod write;

/// The KDBX corpus (`corpus/kdbx/manifest.tsv`) for unit tests, which run with the fast-path and
/// writer checks that integration tests don't get.
#[cfg(test)]
pub(crate) mod corpus {
    use std::path::PathBuf;

    pub(crate) fn directory() -> PathBuf {
        PathBuf::from(std::env::var_os("VAULTA_TEST_KDBX_CORPUS")
            .expect("Run scripts/test-codec-fixtures.sh")).join("corpus/kdbx")
    }

    pub(crate) struct File {
        pub(crate) name: String,
        pub(crate) bytes: Vec<u8>,
        pub(crate) key: crate::CompositeKey,
    }

    /// Every file present: required ones must be (CI has no optional or external ones).
    pub(crate) fn files() -> Vec<File> {
        let dir = directory();
        let manifest = std::fs::read_to_string(dir.join("manifest.tsv")).unwrap();
        let (mut out, mut required) = (Vec::new(), 0);
        for line in manifest.lines().filter(|l| !l.starts_with('#') && !l.trim().is_empty()) {
            let cols: Vec<&str> = line.split('\t').collect();
            if cols[4] != "required" { continue; }
            let path = dir.join(cols[0]);
            required += u32::from(cols[4] == "required");
            let Ok(bytes) = std::fs::read(&path) else {
                assert_ne!(cols[4], "required", "{} is missing", cols[0]);
                continue;
            };
            let mut key = crate::CompositeKey::new();
            match cols[2] {
                "-" => {}
                "<empty>" => key = key.with_password(""),
                pw => key = key.with_password(pw),
            }
            if cols[3] != "-" {
                key = key.with_key_file(&std::fs::read(dir.join(cols[3])).unwrap());
            }
            out.push(File { name: cols[0].to_owned(), bytes, key });
        }
        assert!(required >= 12 && out.len() >= required as usize, "{} files, {required} required", out.len());
        out
    }
}

/// Compare the source tree before projection with the writer's tree. Re-parse
/// the source only for checked reads so neither tree escapes the plaintext scope.
pub(crate) fn representable(
    db: &crate::model::Database,
    source: &str,
    stream_id: u32,
    key: &[u8],
) -> Result<bool, ov_error::OvError> {
    use crate::crypto::InnerStream;
    let mut before = tree::parse_events(source, InnerStream::new(stream_id, key)?.as_mut(), true)?;
    let fresh = ov_crypto::primitives::random_bytes(64)?;
    let stream = || InnerStream::new(crate::header::STREAM_CHACHA20, &fresh);
    let bytes = write::document_into(db, stream()?.unwrap(), zeroize::Zeroizing::new(Vec::new()))?;
    let output = std::str::from_utf8(&bytes).map_err(|_| crate::bytes::err("invalid XML"))?;
    let mut after = tree::parse(output, stream()?.as_mut())?;
    Ok(matches_model(&mut before, &mut after, !has_extensions(db)))
}

// Order may be meaningful to an extension. Only accept such documents if
// even the position of extension elements survives the writer.
fn has_extensions(db: &crate::model::Database) -> bool {
    fn entry(e: &crate::model::Entry) -> bool {
        !e.unknown.is_empty()
            || e.auto_type.as_ref().is_some_and(|a| !a.unknown.is_empty())
            || e.history.iter().any(entry)
    }
    fn group(g: &crate::model::Group) -> bool {
        !g.unknown.is_empty() || g.entries.iter().any(entry) || g.groups.iter().any(group)
    }
    !db.unknown_file.is_empty() || !db.unknown_root.is_empty() || !db.meta.unknown.is_empty() || group(&db.root)
}

fn matches_model<'a>(a: &mut tree::Node<'a>, b: &mut tree::Node<'a>, reorder: bool) -> bool {
    for n in [&mut *a, &mut *b] {
        // Empty collection wrappers, absent default sequences and nil prior
        // groups have identical semantics. Never ignore attributes or children.
        n.children.retain(|c| {
            if !c.children.is_empty() || !c.attrs.is_empty() {
                return true;
            }
            match (n.name, c.name) {
                ("Root", "DeletedObjects") | ("Meta", "CustomIcons")
                | ("Meta" | "Entry" | "Group", "CustomData") | ("Entry", "History") => !c.text.trim_ascii().is_empty(),
                ("Group" | "Entry", "PreviousParentGroup") => !matches!(c.text.as_str(), "" | "AAAAAAAAAAAAAAAAAAAAAA=="),
                ("AutoType", "DefaultSequence") => !c.text.is_empty(),
                _ => true,
            }
        });
    }
    if a.name != b.name || a.text.as_str() != b.text.as_str() || a.raw != b.raw
        || (!a.children.is_empty() && !a.text.is_empty())
        || a.attrs.len() != b.attrs.len()
        || !a.attrs.iter().zip(&b.attrs).all(|((k, v), (l, w))| k == l && v.as_str() == w.as_str())
        || a.children.len() != b.children.len()
    {
        return false;
    }
    // KeePass clients differ in field order. A stable sort preserves order
    // among entries, groups, strings, history snapshots and other repeated tags.
    if reorder {
        a.children.sort_by_key(|c| c.name);
        b.children.sort_by_key(|c| c.name);
    }
    a.children.iter_mut().zip(&mut b.children).all(|(x, y)| matches_model(x, y, reorder))
}

#[cfg(test)]
mod fidelity {
    use super::*;

    #[test]
    fn checked_xml_rejects_namespaces_and_dropped_markup() {
        for xml in [
            r#"<Root xmlns="urn:vendor"/>"#,
            r#"<Root vendor:label="value"/>"#,
            "<vendor:Root/>",
            "<Root><!-- comment --></Root>",
            "<Root><?vendor value?></Root>",
        ] {
            assert!(tree::parse_events(xml, None, true).is_err());
        }
        assert!(tree::parse_events("<Root>xmlns and : are text</Root>", None, true).is_ok());
    }

    #[test]
    fn comparison_normalizes_only_empty_defaults_and_known_field_order() {
        let compare = |source, output, reorder| {
            let mut a = tree::parse(source, None).unwrap();
            let mut b = tree::parse(output, None).unwrap();
            matches_model(&mut a, &mut b, reorder)
        };
        assert!(compare("<Entry><History/></Entry>", "<Entry/>", true));
        assert!(!compare("<Entry><History A='1'/></Entry>", "<Entry/>", true));
        assert!(!compare("<Group><PreviousParentGroup>future</PreviousParentGroup></Group>", "<Group/>", true));
        assert!(!compare("<Entry><X/><UUID/></Entry>", "<Entry><UUID/><X/></Entry>", false));
        assert!(!compare("<Root><Entry>A</Entry><Entry>B</Entry></Root>", "<Root><Entry>B</Entry><Entry>A</Entry></Root>", true));
    }
}
