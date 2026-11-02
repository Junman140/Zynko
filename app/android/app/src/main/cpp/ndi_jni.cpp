#include <jni.h>

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <mutex>
#include <string>
#include <vector>

#if ZYNKO_NDI_SDK_AVAILABLE
#include <Processing.NDI.Lib.h>
#include <Processing.NDI.utilities.h>
#endif

namespace {

#if ZYNKO_NDI_SDK_AVAILABLE
std::mutex sender_mutex;

NDIlib_send_instance_t sender = nullptr;
std::vector<uint8_t> flipped_video_frame;
double clock_offset_ms = 0.0;
int64_t last_video_timestamp_ns = 0;
int64_t last_audio_timestamp_ns = 0;
bool tally_known = false;
bool last_tally_program = false;
bool last_tally_preview = false;
constexpr char kProductMetadata[] =
    "<ndi_product long_name=\"Zynko Broadcast Camera\" "
    "short_name=\"Zynko Camera\" manufacturer=\"Zynko\" "
    "model_name=\"Mobile Camera\" version=\"1.0\" />";

void send_tally_echo_if_changed() {
    NDIlib_tally_t tally{};
    if (!NDIlib_send_get_tally(sender, &tally, 0)) return;
    if (tally_known && tally.on_program == last_tally_program && tally.on_preview == last_tally_preview) {
        return;
    }
    last_tally_program = tally.on_program;
    last_tally_preview = tally.on_preview;
    tally_known = true;

    const std::string xml = std::string("<ndi_tally_echo on_program=\"") +
        (tally.on_program ? "true" : "false") + "\" on_preview=\"" +
        (tally.on_preview ? "true" : "false") + "\"/>";
    NDIlib_metadata_frame_t metadata{};
    metadata.p_data = const_cast<char*>(xml.c_str());
    NDIlib_send_send_metadata(sender, &metadata);
}

bool is_active(jlong handle) {
    return sender != nullptr && reinterpret_cast<jlong>(sender) == handle;
}

int64_t synchronized_timestamp_ns(int64_t capture_monotonic_ns, int64_t& last_timestamp_ns) {
    using Clock = std::chrono::system_clock;
    using SteadyClock = std::chrono::steady_clock;
    const auto now_ns = std::chrono::duration_cast<std::chrono::nanoseconds>(
        Clock::now().time_since_epoch()).count();
    const auto steady_now_ns = std::chrono::duration_cast<std::chrono::nanoseconds>(
        SteadyClock::now().time_since_epoch()).count();
    const auto capture_system_ns = capture_monotonic_ns > 0
        ? now_ns + capture_monotonic_ns - steady_now_ns
        : now_ns;
    const auto offset_ns = static_cast<int64_t>(clock_offset_ms * 1000000.0);
    last_timestamp_ns = std::max<int64_t>(capture_system_ns - offset_ns, last_timestamp_ns + 1);
    return last_timestamp_ns;
}
#endif

jboolean native_available(JNIEnv*, jobject) {
#if ZYNKO_NDI_SDK_AVAILABLE
    return JNI_TRUE;
#else
    return JNI_FALSE;
#endif
}

jlong native_create(JNIEnv* env, jobject, jstring source_name) {
#if ZYNKO_NDI_SDK_AVAILABLE
    const char* name = source_name == nullptr ? nullptr : env->GetStringUTFChars(source_name, nullptr);
    if (source_name != nullptr && name == nullptr) return 0;

    std::lock_guard<std::mutex> guard(sender_mutex);
    if (sender != nullptr) {
        NDIlib_send_destroy(sender);
        sender = nullptr;
        NDIlib_destroy();
    }

    if (!NDIlib_initialize()) {
        if (source_name != nullptr) env->ReleaseStringUTFChars(source_name, name);
        return 0;
    }

    NDIlib_send_create_t settings{};
    settings.p_ndi_name = name;
    settings.p_groups = nullptr;
    settings.clock_video = true;
    settings.clock_audio = true;
    sender = NDIlib_send_create(&settings);
    if (sender != nullptr) {
        tally_known = false;
        NDIlib_metadata_frame_t product_metadata{};
        product_metadata.p_data = const_cast<char*>(kProductMetadata);
        NDIlib_send_add_connection_metadata(sender, &product_metadata);
    }

    if (source_name != nullptr) env->ReleaseStringUTFChars(source_name, name);
    return reinterpret_cast<jlong>(sender);
#else
    (void)env;
    (void)source_name;
    return 0;
#endif
}

jboolean native_set_clock_offset(JNIEnv*, jobject, jlong handle, jdouble offset_ms) {
#if ZYNKO_NDI_SDK_AVAILABLE
    if (!std::isfinite(offset_ms) || std::abs(offset_ms) > 86400000.0) return JNI_FALSE;
    std::lock_guard<std::mutex> guard(sender_mutex);
    if (!is_active(handle)) return JNI_FALSE;
    clock_offset_ms = offset_ms;
    return JNI_TRUE;
#else
    (void)handle;
    (void)offset_ms;
    return JNI_FALSE;
#endif
}

jboolean native_send_video(
    JNIEnv* env,
    jobject,
    jlong handle,
    jobject pixel_buffer,
    jint width,
    jint height,
    jint frame_rate_n,
    jint frame_rate_d,
    jlong capture_timestamp_ns) {
#if ZYNKO_NDI_SDK_AVAILABLE
    if (pixel_buffer == nullptr || width <= 0 || height <= 0 || frame_rate_n <= 0 || frame_rate_d <= 0) {
        return JNI_FALSE;
    }
    const jlong required_bytes = static_cast<jlong>(width) * height * 4;
    auto* pixels = static_cast<const uint8_t*>(env->GetDirectBufferAddress(pixel_buffer));
    if (pixels == nullptr || env->GetDirectBufferCapacity(pixel_buffer) < required_bytes) return JNI_FALSE;

    std::lock_guard<std::mutex> guard(sender_mutex);
    if (!is_active(handle)) return JNI_FALSE;

    flipped_video_frame.resize(static_cast<size_t>(required_bytes));
    const size_t row_bytes = static_cast<size_t>(width) * 4;
    for (jint row = 0; row < height; ++row) {
        const auto* source = pixels + static_cast<size_t>(height - row - 1) * row_bytes;
        auto* destination = flipped_video_frame.data() + static_cast<size_t>(row) * row_bytes;
        std::memcpy(destination, source, row_bytes);
    }

    NDIlib_video_frame_v2_t frame{};
    frame.xres = width;
    frame.yres = height;
    frame.FourCC = NDIlib_FourCC_type_RGBA;
    frame.frame_rate_N = frame_rate_n;
    frame.frame_rate_D = frame_rate_d;
    frame.picture_aspect_ratio = static_cast<float>(width) / static_cast<float>(height);
    frame.frame_format_type = NDIlib_frame_format_type_progressive;
    frame.timestamp = synchronized_timestamp_ns(capture_timestamp_ns, last_video_timestamp_ns);
    frame.timecode = frame.timestamp / 100;
    frame.p_data = flipped_video_frame.data();
    frame.line_stride_in_bytes = static_cast<int>(row_bytes);
    frame.p_metadata = nullptr;
    NDIlib_send_send_video_v2(sender, &frame);
    send_tally_echo_if_changed();
    return JNI_TRUE;
#else
    (void)env;
    (void)handle;
    (void)pixel_buffer;
    (void)width;
    (void)height;
    (void)frame_rate_n;
    (void)frame_rate_d;
    (void)capture_timestamp_ns;
    return JNI_FALSE;
#endif
}

jboolean native_send_audio(
    JNIEnv* env,
    jobject,
    jlong handle,
    jobject sample_buffer,
    jint byte_count,
    jint sample_rate,
    jlong capture_timestamp_ns) {
#if ZYNKO_NDI_SDK_AVAILABLE
    if (sample_buffer == nullptr || byte_count <= 0 || (byte_count % 2) != 0 || sample_rate <= 0) {
        return JNI_FALSE;
    }
    auto* samples = static_cast<int16_t*>(env->GetDirectBufferAddress(sample_buffer));
    if (samples == nullptr || env->GetDirectBufferCapacity(sample_buffer) < byte_count) return JNI_FALSE;

    std::lock_guard<std::mutex> guard(sender_mutex);
    if (!is_active(handle)) return JNI_FALSE;

    NDIlib_audio_frame_interleaved_16s_t frame{};
    frame.sample_rate = sample_rate;
    frame.no_channels = 1;
    frame.no_samples = byte_count / static_cast<jint>(sizeof(int16_t));
    frame.timecode = synchronized_timestamp_ns(capture_timestamp_ns, last_audio_timestamp_ns) / 100;
    frame.reference_level = 0;
    frame.p_data = samples;
    NDIlib_util_send_send_audio_interleaved_16s(sender, &frame);
    return JNI_TRUE;
#else
    (void)env;
    (void)handle;
    (void)sample_buffer;
    (void)byte_count;
    (void)sample_rate;
    (void)capture_timestamp_ns;
    return JNI_FALSE;
#endif
}

void native_destroy(JNIEnv*, jobject, jlong handle) {
#if ZYNKO_NDI_SDK_AVAILABLE
    std::lock_guard<std::mutex> guard(sender_mutex);
    if (is_active(handle)) {
        NDIlib_send_destroy(sender);
        sender = nullptr;
        flipped_video_frame.clear();
        NDIlib_destroy();
    }
#else
    (void)handle;
#endif
}

const JNINativeMethod methods[] = {
    {const_cast<char*>("nativeAvailable"), const_cast<char*>("()Z"), reinterpret_cast<void*>(native_available)},
    {const_cast<char*>("nativeCreate"), const_cast<char*>("(Ljava/lang/String;)J"), reinterpret_cast<void*>(native_create)},
    {const_cast<char*>("nativeSetClockOffset"), const_cast<char*>("(JD)Z"), reinterpret_cast<void*>(native_set_clock_offset)},
    {const_cast<char*>("nativeSendVideo"), const_cast<char*>("(JLjava/nio/ByteBuffer;IIIIJ)Z"), reinterpret_cast<void*>(native_send_video)},
    {const_cast<char*>("nativeSendAudio"), const_cast<char*>("(JLjava/nio/ByteBuffer;IIJ)Z"), reinterpret_cast<void*>(native_send_audio)},
    {const_cast<char*>("nativeDestroy"), const_cast<char*>("(J)V"), reinterpret_cast<void*>(native_destroy)},
};

}  // namespace

JNIEXPORT jint JNI_OnLoad(JavaVM* vm, void*) {
    JNIEnv* env = nullptr;
    if (vm->GetEnv(reinterpret_cast<void**>(&env), JNI_VERSION_1_6) != JNI_OK) return JNI_ERR;
    jclass manager = env->FindClass("dev/zynko/camera_app/CameraNdiManager");
    if (manager == nullptr) return JNI_ERR;
    const jint result = env->RegisterNatives(manager, methods, sizeof(methods) / sizeof(methods[0]));
    env->DeleteLocalRef(manager);
    return result == JNI_OK ? JNI_VERSION_1_6 : JNI_ERR;
}
