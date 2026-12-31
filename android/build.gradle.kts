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

// Disable Android Lint vital tasks on third-party plugin subprojects to prevent
// AGP 9.x JavaDocParser.parseDataItem / List.removeLast() crashes in CI.
subprojects {
    tasks.configureEach {
        if (name.contains("lintVital", ignoreCase = true)) {
            enabled = false
        }
    }
}

// Ensure older Android library plugins (e.g. file_picker 8.x compiled against API 34)
// compile against API 36 to satisfy flutter_plugin_android_lifecycle AAR metadata.
fun Project.forceLibraryCompileSdk(minSdkLevel: Int) {
    val androidExt = extensions.findByName("android") ?: return
    val currentSdk = try {
        val getCompileSdk = androidExt.javaClass.methods.firstOrNull {
            it.name == "getCompileSdk" && it.parameterCount == 0
        }
        (getCompileSdk?.invoke(androidExt) as? Number)?.toInt() ?: 0
    } catch (_: Throwable) {
        0
    }
    if (currentSdk >= minSdkLevel) return

    val updated = try {
        val setCompileSdk = androidExt.javaClass.methods.firstOrNull {
            it.name == "setCompileSdk" &&
                it.parameterCount == 1 &&
                (it.parameterTypes[0] == Int::class.javaPrimitiveType ||
                    it.parameterTypes[0] == Int::class.javaObjectType)
        }
        if (setCompileSdk != null) {
            setCompileSdk.invoke(androidExt, minSdkLevel)
            true
        } else {
            false
        }
    } catch (_: Throwable) {
        false
    } || try {
        val compileSdkVersion = androidExt.javaClass.methods.firstOrNull {
            it.name == "compileSdkVersion" &&
                it.parameterCount == 1 &&
                (it.parameterTypes[0] == Int::class.javaPrimitiveType ||
                    it.parameterTypes[0] == Int::class.javaObjectType)
        }
        if (compileSdkVersion != null) {
            compileSdkVersion.invoke(androidExt, minSdkLevel)
            true
        } else {
            false
        }
    } catch (_: Throwable) {
        false
    }

    if (updated) {
        logger.lifecycle("Forced compileSdk=$minSdkLevel for :$name (was $currentSdk)")
    } else {
        logger.warn("Could not force compileSdk=$minSdkLevel for :$name (current=$currentSdk)")
    }
}

subprojects {
    if (state.executed) {
        forceLibraryCompileSdk(36)
    } else {
        afterEvaluate {
            if (plugins.hasPlugin("com.android.library")) {
                forceLibraryCompileSdk(36)
            }
        }
    }
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
