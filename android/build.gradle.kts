allprojects {
    repositories {
        google()
        mavenCentral()
    }
}

// Las piezas de Flutter (io.flutter) solo están en el servidor de Flutter, que el complemento de Flutter agrega de último.
// Sin esta regla Gradle las pide antes a los demás, y si Maven Central rechaza a la máquina (429) se cae la compilación
// (PR 226 y 225, diciembre de 2026). Vale también para las direcciones que agregan los complementos y ci/copia-maven-central.
allprojects {
    repositories.withType<MavenArtifactRepository>().configureEach {
        if (!url.path.endsWith("download.flutter.io")) content { excludeGroup("io.flutter") }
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
