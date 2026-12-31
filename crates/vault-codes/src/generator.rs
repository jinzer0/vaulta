use crate::Error::{self, InvalidOptions};
use rand::{
    Rng, SeedableRng,
    distr::{Distribution, weighted::WeightedIndex},
    rngs::{OsRng, StdRng},
};
use serde::Deserialize;
use serde_json::{Value, json};
use std::sync::LazyLock;

const LOWER: &str = "abcdefghijklmnopqrstuvwxyz";
const UPPER: &str = "ABCDEFGHIJKLMNOPQRSTUVWXYZ";
const DIGITS: &str = "0123456789";
const SYMBOLS: &str = r##"!"#$%&'()*+,-./:;<=>?@[\]^_`{|}~"##;
static WORDS: LazyLock<Vec<&'static str>> = LazyLock::new(|| {
    include_str!("../eff_large_wordlist.txt")
        .lines()
        .filter_map(|line| line.split_once('\t').map(|(_, word)| word))
        .filter(|word| word.bytes().all(|b| b.is_ascii_lowercase()))
        .collect()
});

#[derive(Deserialize, Default, Clone, Copy)]
#[serde(rename_all = "lowercase")]
enum Case {
    #[default]
    Lower,
    Upper,
    Title,
}
impl Case {
    fn apply(self, s: &mut str) {
        match self {
            Self::Lower => (),
            Self::Upper => s.make_ascii_uppercase(),
            Self::Title => s[..1].make_ascii_uppercase(),
        }
    }
}

fn yes() -> bool {
    true
}
fn default_length() -> usize {
    20
}
fn default_words() -> usize {
    6
}
fn default_user_length() -> usize {
    12
}
fn dash() -> String {
    "-".to_owned()
}

#[derive(Deserialize)]
#[serde(tag = "kind", rename_all = "lowercase", deny_unknown_fields)]
enum Options {
    Password {
        #[serde(default = "default_length")]
        length: usize,
        #[serde(default = "yes")]
        lower: bool,
        #[serde(default = "yes")]
        upper: bool,
        #[serde(default = "yes")]
        digits: bool,
        #[serde(default = "yes")]
        symbols: bool,
        #[serde(default)]
        exclude: String,
        #[serde(default = "yes", rename = "requireEach")]
        require_each: bool,
    },
    Pin {
        #[serde(default = "default_words")]
        length: usize,
    },
    Username {
        #[serde(default = "default_user_length")]
        length: usize,
        #[serde(default)]
        case: Case,
        #[serde(default = "yes")]
        digits: bool,
        #[serde(default)]
        prefix: String,
        #[serde(default)]
        suffix: String,
    },
    Passphrase {
        #[serde(default = "default_words")]
        words: usize,
        #[serde(default = "dash")]
        separator: String,
        #[serde(default)]
        case: Case,
    },
}

fn valid_format(value: &str) -> bool {
    value.len() <= 128 && !value.chars().any(char::is_control)
}

pub fn generate(options: &Value) -> Result<Value, Error> {
    let mut settings = options.as_object().ok_or(InvalidOptions)?.clone();
    settings.entry("kind").or_insert(json!("password"));
    let opts = serde_json::from_value(Value::Object(settings)).map_err(|_| InvalidOptions)?;
    let rng = &mut StdRng::try_from_rng(&mut OsRng).map_err(|_| Error::RandomUnavailable)?;
    let (value, entropy) = match opts {
        Options::Password {
            length,
            lower,
            upper,
            digits,
            symbols,
            exclude,
            require_each,
        } => {
            if exclude.len() > 4096 {
                return Err(InvalidOptions);
            }
            let groups: Vec<_> = [
                (lower, LOWER),
                (upper, UPPER),
                (digits, DIGITS),
                (symbols, SYMBOLS),
            ]
            .into_iter()
            .filter(|(enabled, _)| *enabled)
            .map(|(_, chars)| {
                chars
                    .bytes()
                    .filter(|b| !exclude.contains(*b as char))
                    .collect::<Vec<_>>()
            })
            .filter(|group| require_each || !group.is_empty())
            .collect();
            sample(rng, length, &groups, require_each)?
        }
        Options::Pin { length } => sample(rng, length, &[DIGITS.as_bytes().to_vec()], false)?,
        Options::Username {
            length,
            case,
            digits,
            prefix,
            suffix,
        } => {
            if !valid_format(&prefix) || !valid_format(&suffix) {
                return Err(InvalidOptions);
            }
            let mut alphabet = LOWER.as_bytes().to_vec();
            if digits {
                alphabet.extend_from_slice(DIGITS.as_bytes())
            }
            let (mut user, bits) = sample(rng, length, &[alphabet], false)?;
            case.apply(&mut user);
            (format!("{prefix}{user}{suffix}"), bits)
        }
        Options::Passphrase {
            words,
            separator,
            case,
        } => {
            if !(1..=32).contains(&words) || !valid_format(&separator) {
                return Err(InvalidOptions);
            }
            let mut phrase = String::new();
            for index in 0..words {
                if index > 0 {
                    phrase.push_str(&separator)
                }
                let start = phrase.len();
                phrase.push_str(WORDS[rng.random_range(0..WORDS.len())]);
                case.apply(&mut phrase[start..]);
            }
            (phrase, words as f64 * (WORDS.len() as f64).log2())
        }
    };
    Ok(json!({"value":value,"entropy":entropy}))
}

// p[n][mask] is the probability of covering all still-required groups in n
// independent draws. Weight the next group by its number of valid continuations.
// This avoids rejection loops even if exclusions leave a very small group.
fn sample(
    rng: &mut StdRng,
    length: usize,
    groups: &[Vec<u8>],
    required: bool,
) -> Result<(String, f64), Error> {
    if !(1..=256).contains(&length) || groups.is_empty() || groups.iter().any(Vec::is_empty) {
        return Err(InvalidOptions);
    }
    let total = groups.iter().map(Vec::len).sum::<usize>() as f64;
    let mut missing = if required { (1 << groups.len()) - 1 } else { 0 };
    let mut p = vec![[0.; 16]; length + 1];
    p[0][0] = 1.;
    let weights = |row: [f64; 16], mask: usize| {
        groups
            .iter()
            .enumerate()
            .map(move |(i, g)| g.len() as f64 * row[mask & !(1 << i)])
    };
    for n in 1..=length {
        for mask in 0..=missing {
            p[n][mask] = weights(p[n - 1], mask).sum::<f64>() / total;
        }
    }
    if p[length][missing] == 0. {
        return Err(InvalidOptions);
    }
    let bits = length as f64 * total.log2() + p[length][missing].log2();
    let mut value = String::with_capacity(length);
    for n in (0..length).rev() {
        let choice = WeightedIndex::new(weights(p[n], missing))
            .map_err(|_| InvalidOptions)?
            .sample(rng);
        let group = &groups[choice];
        value.push(group[rng.random_range(0..group.len())] as char);
        missing &= !(1 << choice);
    }
    Ok((value, bits))
}
