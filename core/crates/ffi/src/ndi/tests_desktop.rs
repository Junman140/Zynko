#[cfg(all(
    test,
    any(target_os = "linux", target_os = "windows", target_os = "macos")
))]
mod tests {
    #[test]
    fn thumbnails_downscale_without_changing_pixel_order() {
        let frame = crate::api::ndi::NdiVideoFrame {
            width: 4,
            height: 2,
            frame_rate_n: 30,
            frame_rate_d: 1,
            frame_number: 7,
            data: (0_u8..32).collect(),
        };
        let thumbnail = crate::ndi_native::desktop::resize_frame(&frame, 2, 1).unwrap();
        assert_eq!((thumbnail.width, thumbnail.height), (2, 1));
        assert_eq!(thumbnail.frame_number, 7);
        assert_eq!(thumbnail.data, vec![0, 1, 2, 3, 8, 9, 10, 11]);
    }

    #[test]
    #[ignore = "requires the staged NDI SDK and local network access"]
    fn receives_a_frame_from_a_local_ndi_test_sender() {
        crate::ndi_native::desktop::run_loopback_test().expect("NDI loopback receive should work");
    }
}
