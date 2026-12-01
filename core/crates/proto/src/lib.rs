use serde::{Deserialize, Serialize};

pub const PROTOCOL_VERSION: u16 = 2;
pub const MIN_SUPPORTED_PROTOCOL_VERSION: u16 = PROTOCOL_VERSION - 1;

pub fn unix_time_ms() -> u64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|elapsed| elapsed.as_millis() as u64)
        .unwrap_or(0)
}

/// Timing and transport constants shared by the WebSocket client and server
/// (Part 6.6 rules 4–6).
#[derive(Clone, Debug)]
pub struct LinkConfig {
    /// Protocol ping interval (2 seconds).
    pub heartbeat_interval: std::time::Duration,
    /// Consider the peer offline after this much silence (6 seconds).
    pub offline_timeout: std::time::Duration,
    /// Slider messages coalesce to at most one per window (30/second).
    pub slider_window: std::time::Duration,
    /// How long a request waits for its reply before failing.
    pub request_timeout: std::time::Duration,
}

impl Default for LinkConfig {
    fn default() -> Self {
        Self {
            heartbeat_interval: std::time::Duration::from_secs(2),
            offline_timeout: std::time::Duration::from_secs(6),
            slider_window: std::time::Duration::from_millis(33),
            request_timeout: std::time::Duration::from_secs(5),
        }
    }
}

#[derive(Clone, Copy, Debug, Deserialize, PartialEq, Serialize)]
#[serde(rename_all = "lowercase")]
pub enum MessageType {
    Cmd,
    Res,
    Evt,
    Ping,
    Pong,
}

impl MessageType {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Cmd => "cmd",
            Self::Res => "res",
            Self::Evt => "evt",
            Self::Ping => "ping",
            Self::Pong => "pong",
        }
    }
}

#[derive(Clone, Copy, Debug, Deserialize, PartialEq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum ErrorCode {
    Unauthorized,
    Unsupported,
    OutOfRange,
    Busy,
    BadState,
    UnsupportedVersion,
}

impl ErrorCode {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Unauthorized => "unauthorized",
            Self::Unsupported => "unsupported",
            Self::OutOfRange => "out_of_range",
            Self::Busy => "busy",
            Self::BadState => "bad_state",
            Self::UnsupportedVersion => "unsupported_version",
        }
    }
}

#[derive(Clone, Debug, Deserialize, PartialEq, Serialize)]
pub struct ProtocolError {
    pub code: ErrorCode,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub field: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub min: Option<f64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub max: Option<f64>,
}

impl ProtocolError {
    pub fn new(code: ErrorCode) -> Self {
        Self {
            code,
            field: None,
            min: None,
            max: None,
        }
    }

    pub fn out_of_range(field: impl Into<String>, min: f64, max: f64) -> Self {
        Self {
            code: ErrorCode::OutOfRange,
            field: Some(field.into()),
            min: Some(min),
            max: Some(max),
        }
    }
}

/// Versioned JSON envelope shared by cameras, the hub, and controllers.
#[derive(Clone, Debug, Deserialize, PartialEq, Serialize)]
pub struct Message {
    pub v: u16,
    pub id: String,
    #[serde(rename = "type")]
    pub kind: MessageType,
    pub name: String,
    /// Unix time in milliseconds, used for message correlation and clock sync.
    pub ts: u64,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub payload: Option<serde_json::Value>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub ok: Option<bool>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub error: Option<ProtocolError>,
}

impl Message {
    pub fn command(
        id: impl Into<String>,
        name: impl Into<String>,
        ts: u64,
        payload: serde_json::Value,
    ) -> Self {
        Self {
            v: PROTOCOL_VERSION,
            id: id.into(),
            kind: MessageType::Cmd,
            name: name.into(),
            ts,
            payload: Some(payload),
            ok: None,
            error: None,
        }
    }

    pub fn reply(
        id: impl Into<String>,
        name: impl Into<String>,
        ts: u64,
        payload: serde_json::Value,
    ) -> Self {
        Self {
            v: PROTOCOL_VERSION,
            id: id.into(),
            kind: MessageType::Res,
            name: name.into(),
            ts,
            payload: Some(payload),
            ok: Some(true),
            error: None,
        }
    }

    pub fn reply_for(request: &Message, ts: u64, payload: serde_json::Value) -> Self {
        let mut reply = Self::reply(request.id.clone(), request.name.clone(), ts, payload);
        reply.v = request.v;
        reply
    }

    pub fn error(
        id: impl Into<String>,
        name: impl Into<String>,
        ts: u64,
        error: ProtocolError,
    ) -> Self {
        Self {
            v: PROTOCOL_VERSION,
            id: id.into(),
            kind: MessageType::Res,
            name: name.into(),
            ts,
            payload: None,
            ok: Some(false),
            error: Some(error),
        }
    }

    pub fn error_for(request: &Message, ts: u64, error: ProtocolError) -> Self {
        let mut reply = Self::error(request.id.clone(), request.name.clone(), ts, error);
        reply.v = request.v;
        reply
    }

    pub fn event(
        id: impl Into<String>,
        name: impl Into<String>,
        ts: u64,
        payload: serde_json::Value,
    ) -> Self {
        Self {
            v: PROTOCOL_VERSION,
            id: id.into(),
            kind: MessageType::Evt,
            name: name.into(),
            ts,
            payload: Some(payload),
            ok: None,
            error: None,
        }
    }

    pub fn validate_version(&self) -> Result<(), ProtocolError> {
        if (MIN_SUPPORTED_PROTOCOL_VERSION..=PROTOCOL_VERSION).contains(&self.v) {
            Ok(())
        } else {
            Err(ProtocolError::new(ErrorCode::UnsupportedVersion))
        }
    }
}

impl std::fmt::Display for Message {
    fn fmt(&self, formatter: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        let encoded = serde_json::to_string(self).map_err(|_| std::fmt::Error)?;
        formatter.write_str(&encoded)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn command_matches_the_protocol_envelope() {
        let message = Message::command(
            "c1f2",
            "camera.set",
            1_761_640_000_123,
            json!({ "iso": 400, "shutter_us": 8333, "wb_kelvin": 5600 }),
        );

        assert_eq!(
            serde_json::to_value(message).unwrap(),
            json!({
                "v": 2,
                "id": "c1f2",
                "type": "cmd",
                "name": "camera.set",
                "ts": 1_761_640_000_123_u64,
                "payload": { "iso": 400, "shutter_us": 8333, "wb_kelvin": 5600 }
            })
        );
    }

    #[test]
    fn errors_serialize_with_the_documented_codes_and_range() {
        let error = ProtocolError::out_of_range("iso", 50.0, 3200.0);

        assert_eq!(
            serde_json::to_value(error).unwrap(),
            json!({ "code": "out_of_range", "field": "iso", "min": 50.0, "max": 3200.0 })
        );
    }

    #[test]
    fn unsupported_versions_are_rejected() {
        let mut message = Message::command("1", "state.get", 0, json!({}));
        message.v = PROTOCOL_VERSION + 1;

        assert_eq!(
            message.validate_version(),
            Err(ProtocolError::new(ErrorCode::UnsupportedVersion))
        );

        message.v = MIN_SUPPORTED_PROTOCOL_VERSION - 1;
        assert_eq!(
            message.validate_version(),
            Err(ProtocolError::new(ErrorCode::UnsupportedVersion))
        );
    }

    #[test]
    fn current_and_previous_versions_are_accepted_and_replies_echo_the_peer_version() {
        for version in MIN_SUPPORTED_PROTOCOL_VERSION..=PROTOCOL_VERSION {
            let mut request = Message::command("req", "state.get", 0, json!({}));
            request.v = version;
            request.validate_version().unwrap();

            assert_eq!(Message::reply_for(&request, 1, json!({})).v, version);
            assert_eq!(
                Message::error_for(&request, 1, ProtocolError::new(ErrorCode::Unsupported)).v,
                version
            );
        }
    }

    #[test]
    fn ping_without_a_payload_round_trips() {
        let message = Message {
            v: PROTOCOL_VERSION,
            id: "ping-1".into(),
            kind: MessageType::Ping,
            name: "heartbeat".into(),
            ts: 123,
            payload: None,
            ok: None,
            error: None,
        };
        let encoded = serde_json::to_string(&message).unwrap();
        let decoded: Message = serde_json::from_str(&encoded).unwrap();

        assert_eq!(decoded, message);
        assert!(!encoded.contains("payload"));
    }

    #[test]
    fn the_documented_error_reply_decodes_and_reencodes() {
        let fixture = r#"{
            "v": 1,
            "id": "c1f2",
            "type": "res",
            "name": "camera.set",
            "ts": 1761640000130,
            "ok": false,
            "error": { "code": "out_of_range", "field": "iso", "min": 50, "max": 3200 }
        }"#;

        let decoded: Message = serde_json::from_str(fixture).unwrap();
        assert_eq!(decoded.kind, MessageType::Res);
        assert_eq!(decoded.ok, Some(false));
        let error = decoded.error.clone().unwrap();
        assert_eq!(error.code, ErrorCode::OutOfRange);
        assert_eq!(error.field.as_deref(), Some("iso"));
        assert_eq!(error.min, Some(50.0));
        assert_eq!(error.max, Some(3200.0));

        let reencoded = serde_json::to_value(&decoded).unwrap();
        assert_eq!(reencoded["ok"], serde_json::json!(false));
        assert_eq!(
            reencoded["error"],
            serde_json::json!({ "code": "out_of_range", "field": "iso", "min": 50.0, "max": 3200.0 })
        );
    }

    #[test]
    fn success_replies_and_events_follow_the_envelope() {
        let request = Message::command(
            "c1f2",
            "camera.set",
            1_761_640_000_123,
            json!({ "iso": 400 }),
        );
        let reply = Message::reply_for(&request, 1_761_640_000_130, json!({ "iso": 400 }));

        assert_eq!(reply.id, request.id);
        assert_eq!(reply.name, request.name);
        assert_eq!(reply.kind, MessageType::Res);
        assert_eq!(reply.ok, Some(true));

        let event = Message::event(
            "e7a1",
            "state.changed",
            1_761_640_000_140,
            json!({ "writer": "hub", "changed": { "iso": 400 } }),
        );
        let round_tripped: Message =
            serde_json::from_str(&serde_json::to_string(&event).unwrap()).unwrap();
        assert_eq!(round_tripped, event);
        assert_eq!(round_tripped.kind, MessageType::Evt);
        assert_eq!(round_tripped.payload.unwrap()["writer"], json!("hub"));
    }

    #[test]
    fn error_replies_echo_the_request_identity() {
        let request = Message::command("ab12", "caps.get", 5, json!({}));
        let reply = Message::error_for(
            &request,
            6,
            ProtocolError::new(ErrorCode::UnsupportedVersion),
        );

        assert_eq!(reply.id, "ab12");
        assert_eq!(reply.name, "caps.get");
        assert_eq!(reply.ok, Some(false));
        assert_eq!(reply.error.unwrap().code.as_str(), "unsupported_version");
    }

    #[test]
    fn malformed_and_incomplete_messages_are_rejected() {
        assert!(serde_json::from_str::<Message>("not json").is_err());

        let missing_id = r#"{ "v": 1, "type": "cmd", "name": "state.get", "ts": 1 }"#;
        assert!(serde_json::from_str::<Message>(missing_id).is_err());

        let unknown_type = r#"{ "v": 1, "id": "x", "type": "other", "name": "n", "ts": 1 }"#;
        assert!(serde_json::from_str::<Message>(unknown_type).is_err());
    }

    #[test]
    fn enum_wire_strings_match_the_documented_names() {
        assert_eq!(MessageType::Cmd.as_str(), "cmd");
        assert_eq!(MessageType::Res.as_str(), "res");
        assert_eq!(MessageType::Evt.as_str(), "evt");
        assert_eq!(ErrorCode::OutOfRange.as_str(), "out_of_range");
        assert_eq!(ErrorCode::Unsupported.as_str(), "unsupported");
        assert_eq!(ErrorCode::BadState.as_str(), "bad_state");
    }
}
