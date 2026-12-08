allprojects {
    repositories {
        google()
        mavenCentral()
    }
}

// geocoding_android hardcodes compileSdk 33, which is too old for its own
// transitive AndroidX dependencies (they require 34+). Force it up.
// Registered first, before evaluationDependsOn below forces early
// evaluation of subprojects (which would make afterEvaluate too late).
subprojects {
    afterEvaluate {
        plugins.withId("com.android.library") {
            extensions.configure<com.android.build.gradle.LibraryExtension> {
                if (compileSdk != null && compileSdk!! < 34) {
                    compileSdk = 34
                }
            }
        }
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

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
