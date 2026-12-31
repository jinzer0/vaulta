//! Offline generation. Errors never retain user input.
mod generator;
mod migration;
mod otp;

pub use generator::generate;
pub use migration::migration;
pub use otp::otp;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Error {
    InvalidOptions,
    InvalidOtp,
    InvalidMigration,
    RandomUnavailable,
}

impl std::fmt::Display for Error {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str(match self {
            Self::InvalidOptions => "invalid or unsatisfiable generator options",
            Self::InvalidOtp => "invalid or unsupported OTP settings",
            Self::InvalidMigration => "invalid or unsupported migration payload",
            Self::RandomUnavailable => "secure randomness unavailable",
        })
    }
}

impl std::error::Error for Error {}
