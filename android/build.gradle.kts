// FILE: android/build.gradle.kts

allprojects {
    repositories {
        google()
        mavenCentral()
    }
}

val newBuildDir: Directory = rootProject.layout.buildDirectory.dir("../../build").get()
rootProject.layout.buildDirectory.value(newBuildDir)

subprojects {
    val newSubprojectBuildDir: Directory = newBuildDir.dir(project.name)
    project.layout.buildDirectory.value(newSubprojectBuildDir)
}

subprojects {
    project.evaluationDependsOn(":app")

    // --- SCRIPT PERBAIKAN "ANTI-GAGAL" ---
    // Kita definisikan fungsi untuk memaksa versi Android
    val forceAndroidVersion = {
        // Cari ekstensi 'android' (baik itu aplikasi atau library)
        val android = project.extensions.findByName("android")
        // Jika ketemu dan itu adalah BaseExtension (milik Android Gradle Plugin)
        if (android != null && android is com.android.build.gradle.BaseExtension) {
            // Paksa ke versi 36
            android.compileSdkVersion(36)
            android.defaultConfig {
                targetSdkVersion(36)
            }
        }
    }

    // LOGIKA KUNCI:
    // Cek status project.
    // 1. Jika sudah dievaluasi (Executed), jalankan fungsi LANGSUNG (Menghindari error "already evaluated").
    // 2. Jika belum, masukkan ke antrian afterEvaluate.
    if (project.state.executed) {
        forceAndroidVersion()
    } else {
        project.afterEvaluate {
            forceAndroidVersion()
        }
    }
    // -------------------------------------
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}