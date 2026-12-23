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
// C in plugins names its source files by path. Name them by plugin instead, so
// the libraries are the same wherever the pub cache and the NDK are. The build
// ID hashes debug info, which names Gradle's per-path build directory, so leave
// it out.
subprojects {
    plugins.withId("com.android.library") {
        extensions.configure<com.android.build.gradle.LibraryExtension> {
            val flags = arrayOf(
                "-ffile-prefix-map=${projectDir.parent}=/${project.name}",
                "-ffile-prefix-map=$ndkDirectory=/ndk",
            )
            defaultConfig.externalNativeBuild.cmake {
                cFlags(*flags)
                cppFlags(*flags)
                arguments("-DCMAKE_SHARED_LINKER_FLAGS=-Wl,--build-id=none")
            }
        }
    }
}
subprojects {
    project.evaluationDependsOn(":app")
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
