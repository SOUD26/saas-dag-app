package com.saasdag.saas_dag_app

import android.content.res.AssetFileDescriptor
import android.content.res.Resources
import android.os.ParcelFileDescriptor
import org.robolectric.annotation.Implementation
import org.robolectric.annotation.Implements
import org.robolectric.shadows.ShadowResources
import java.io.File

/**
 * Las pruebas corren sin los recursos del APK: sin esto el reproductor de la sirena nunca arranca y no se puede ver que se
 * calle. Le da el archivo de verdad; con [falta], el teléfono no lo puede abrir.
 */
@Implements(Resources::class)
class SonidoDeLaSirena : ShadowResources() {
    @Implementation
    protected fun openRawResourceFd(id: Int): AssetFileDescriptor {
        if (falta) throw Resources.NotFoundException("siren")
        val f = File("src/main/res/raw").listFiles()!!.first { it.nameWithoutExtension == "siren" }
        return AssetFileDescriptor(ParcelFileDescriptor.open(f, ParcelFileDescriptor.MODE_READ_ONLY), 0, f.length())
    }

    companion object { var falta = false }
}
