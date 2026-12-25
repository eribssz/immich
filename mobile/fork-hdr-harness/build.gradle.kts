plugins {
  id("com.android.application") version "8.13.0"
  id("org.jetbrains.kotlin.android") version "2.2.20"
}
kotlin { jvmToolchain(21) }
android {
  namespace = "fork.hdr.harness"
  compileSdk = 36
  defaultConfig {
    applicationId = "fork.hdr.harness"
    minSdk = 34
    targetSdk = 36
    testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
  }
}
// The app's own file, so what's tested is what ships.
val detail = file("../android/app/src/main/kotlin/app/alextran/immich/fork/ForkHdrDetail.kt")
val copy = tasks.register<Copy>("copyDetail") {
  from(detail)
  into(layout.buildDirectory.dir("fork-src"))
}
android.sourceSets["main"].kotlin.srcDir(layout.buildDirectory.dir("fork-src"))
tasks.withType<org.jetbrains.kotlin.gradle.tasks.KotlinCompile>().configureEach { dependsOn(copy) }
dependencies {
  implementation("androidx.exifinterface:exifinterface:1.4.1")
  implementation("androidx.annotation:annotation:1.9.1")
  androidTestImplementation("androidx.test:runner:1.6.2")
  androidTestImplementation("androidx.test.ext:junit:1.2.1")
}
