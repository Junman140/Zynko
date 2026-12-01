package dev.zynko.camera_app

/** Tracks the latest USB output request so stale async failures cannot undo a newer command. */
internal class CameraUsbOutputRequestState(initiallyRequested: Boolean) {
    @Volatile
    var requested: Boolean = initiallyRequested
        private set

    private var revision = 0

    @Synchronized
    fun begin(enabled: Boolean): Request {
        val request = Request(++revision, requested)
        requested = enabled
        return request
    }

    @Synchronized
    fun rollback(request: Request): Boolean {
        if (request.revision != revision) return false
        requested = request.previousValue
        revision++
        return true
    }

    @Synchronized
    fun isCurrent(request: Request): Boolean = request.revision == revision

    internal data class Request(val revision: Int, val previousValue: Boolean)
}
