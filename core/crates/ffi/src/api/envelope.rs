use zynko_proto::Message;

#[derive(Debug)]
pub struct EnvelopeSummary {
    pub version: u16,
    pub id: String,
    pub kind: String,
    pub name: String,
    pub ok: Option<bool>,
    pub error_code: Option<String>,
}

#[flutter_rust_bridge::frb(sync)]
pub fn decode_envelope(json: String) -> Result<EnvelopeSummary, String> {
    let message: Message = serde_json::from_str(&json).map_err(|error| error.to_string())?;
    message
        .validate_version()
        .map_err(|error| error.code.as_str().to_string())?;
    Ok(EnvelopeSummary {
        version: message.v,
        id: message.id,
        kind: message.kind.as_str().to_string(),
        name: message.name,
        ok: message.ok,
        error_code: message
            .error
            .as_ref()
            .map(|error| error.code.as_str().to_string()),
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn decodes_the_documented_command_fixture() {
        let fixture = r#"{
            "v": 1,
            "id": "c1f2",
            "type": "cmd",
            "name": "camera.set",
            "ts": 1761640000123,
            "payload": { "iso": 400, "shutter_us": 8333, "wb_kelvin": 5600 }
        }"#;

        let summary = decode_envelope(fixture.to_string()).unwrap();
        assert_eq!(summary.version, 1);
        assert_eq!(summary.id, "c1f2");
        assert_eq!(summary.kind, "cmd");
        assert_eq!(summary.name, "camera.set");
        assert_eq!(summary.ok, None);
        assert_eq!(summary.error_code, None);
    }

    #[test]
    fn reports_error_replies_and_rejects_bad_input() {
        let error_reply = r#"{
            "v": 1, "id": "c1f2", "type": "res", "name": "camera.set", "ts": 1761640000130, "ok": false,
            "error": { "code": "out_of_range", "field": "iso", "min": 50, "max": 3200 }
        }"#;
        let summary = decode_envelope(error_reply.to_string()).unwrap();
        assert_eq!(summary.ok, Some(false));
        assert_eq!(summary.error_code.as_deref(), Some("out_of_range"));

        let future = format!(
            r#"{{ "v": {}, "id": "x", "type": "cmd", "name": "n", "ts": 1 }}"#,
            zynko_proto::PROTOCOL_VERSION + 1
        );
        assert_eq!(decode_envelope(future).unwrap_err(), "unsupported_version");
        assert!(decode_envelope("not json".to_string()).is_err());
    }
}
