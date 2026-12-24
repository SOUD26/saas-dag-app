// Solo para las pruebas de Kotlin en un PR (`./gradlew --init-script`): busca las librerías primero en la copia de Maven
// Central que mantiene Google. Maven Central rechaza con 429 a las máquinas compartidas de GitHub (PR 224, 2026-12-24).
// Lo que la copia no tenga se busca donde siempre. La compilación que se publica no lo usa.
allprojects {
    repositories {
        maven {
            name = "copiaDeMavenCentral"
            url = uri("https://maven-central.storage-download.googleapis.com/maven2")
        }
    }
}
