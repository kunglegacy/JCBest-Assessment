allprojects {
    repositories {
        google()
        mavenCentral()
    }
}

val newBuildDir: Directory =
    rootProject.layout.buildDirectory
        .dir("../../build")
        .get()
rootProject.layout.buildDirectory.value(newBuildDir)

subprojects {
    val newSubprojectBuildDir: Directory = newBuildDir.dir(project.name)
    project.layout.buildDirectory.value(newSubprojectBuildDir)
}
subprojects {
    project.evaluationDependsOn(":app")
}

// Ensure older Android library plugins (e.g. file_picker 8.x compiled against API 34)
// compile against API 36 to satisfy flutter_plugin_android_lifecycle AAR metadata.
subprojects {
    plugins.withId("com.android.library") {
        val androidExt = extensions.findByName("android")
        if (androidExt != null) {
            try {
                val getCompileSdk = androidExt.javaClass.getMethod("getCompileSdk")
                val currentSdk = getCompileSdk.invoke(androidExt) as? Int ?: 0
                if (currentSdk < 36) {
                    val setCompileSdk = androidExt.javaClass.getMethod(
                        "setCompileSdk",
                        Int::class.javaPrimitiveType,
                    )
                    setCompileSdk.invoke(androidExt, 36)
                }
            } catch (_: Throwable) {
                try {
                    val compileSdkVersion = androidExt.javaClass.getMethod(
                        "compileSdkVersion",
                        Int::class.javaPrimitiveType,
                    )
                    compileSdkVersion.invoke(androidExt, 36)
                } catch (_: Throwable) {
                }
            }
        }
    }
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
