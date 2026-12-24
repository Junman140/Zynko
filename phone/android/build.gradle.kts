plugins {
    id("com.android.application") version "9.1.0" apply false
    // Puts Kotlin 2.4 on the build classpath for AGP's built-in Kotlin, so
    // it can read StreamPack (built with Kotlin 2.4).
    id("org.jetbrains.kotlin.android") version "2.4.0" apply false
}
