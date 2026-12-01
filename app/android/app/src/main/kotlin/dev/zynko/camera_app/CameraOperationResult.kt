package dev.zynko.camera_app

/** Completion callback shared by asynchronous camera service operations. */
interface CameraOperationResult {
    fun success(result: Any?)
    fun error(code: String, message: String?, details: Any?)
    fun notImplemented()
}
