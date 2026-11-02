use std::fmt;

use zynko_proto::ProtocolError;

#[derive(Debug, PartialEq)]
pub enum ClientError {
    Connect(String),
    Tls(String),
    Auth(ProtocolError),
    Rejected(ProtocolError),
    Offline,
    Timeout,
}

impl fmt::Display for ClientError {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Connect(message) => write!(formatter, "connect failed: {message}"),
            Self::Tls(message) => write!(formatter, "TLS error: {message}"),
            Self::Auth(error) => write!(formatter, "authentication rejected: {:?}", error.code),
            Self::Rejected(error) => {
                write!(formatter, "request rejected: {:?}", error.code)
            }
            Self::Offline => formatter.write_str("link is offline"),
            Self::Timeout => formatter.write_str("request timed out"),
        }
    }
}

impl std::error::Error for ClientError {}
