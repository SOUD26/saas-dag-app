"""Ajusta lo generado por `flutter create` (idempotente): permisos de internet y ubicación,
retorno de Google (deep link), reglas del lector de texto, nombre visible y título web."""
import os
import pathlib
import re

manifest = pathlib.Path("android/app/src/main/AndroidManifest.xml")
text = manifest.read_text()

if "android.permission.INTERNET" not in text:
    text = text.replace(
        "<application",
        '<uses-permission android:name="android.permission.INTERNET"/>\n    <application',
        1,
    )

# Ubicación: el supervisor marca el sitio con "Usar mi ubicación" y el guarda inicia turno con GPS.
for perm in ("ACCESS_FINE_LOCATION", "ACCESS_COARSE_LOCATION", "CAMERA"):
    if f"android.permission.{perm}" not in text:
        text = text.replace(
            "<application",
            f'<uses-permission android:name="android.permission.{perm}"/>\n    <application',
            1,
        )

# Alarma de pánico con la app cerrada: notificaciones (Android 13+), batería sin restricción,
# acceso a "No molestar" y vibración. El canal con sirena se crea en MainActivity.kt.
for perm in ("POST_NOTIFICATIONS", "REQUEST_IGNORE_BATTERY_OPTIMIZATIONS", "ACCESS_NOTIFICATION_POLICY", "VIBRATE",
             "USE_FULL_SCREEN_INTENT", "WAKE_LOCK", "FOREGROUND_SERVICE",
             "FOREGROUND_SERVICE_MEDIA_PLAYBACK", "FOREGROUND_SERVICE_SPECIAL_USE", "FOREGROUND_SERVICE_LOCATION",
             "SYSTEM_ALERT_WINDOW", "SEND_SMS"):
    if f"android.permission.{perm}" not in text:
        text = text.replace(
            "<application",
            f'<uses-permission android:name="android.permission.{perm}"/>\n    <application',
            1,
        )

# Alarma nativa: servicio propio de Firebase (reemplaza al del plugin, al que hereda) y pantalla roja
# que se enciende sobre el bloqueo. Ver PanicMessagingService.kt / PanicAlarm.kt / PanicAlarmActivity.kt.
if 'xmlns:tools=' not in text:
    text = text.replace('<manifest xmlns:android="http://schemas.android.com/apk/res/android"',
                        '<manifest xmlns:android="http://schemas.android.com/apk/res/android"\n    xmlns:tools="http://schemas.android.com/tools"', 1)
if "PanicAlarmService" not in text:
    # versión anterior del bloque (sin el servicio de sirena): se quita y se vuelve a poner completo
    text = re.sub(r"        <service android:name=\"io\.flutter\.plugins\.firebase\.messaging\.FlutterFirebaseMessagingService\".*?android:theme=\"@android:style/Theme\.Material\.NoActionBar\.Fullscreen\"/>\n", "", text, flags=re.S)
if "PanicMessagingService" not in text:
    block = (
        '        <service android:name="io.flutter.plugins.firebase.messaging.FlutterFirebaseMessagingService"\n'
        '            tools:node="remove"/>\n'
        '        <service android:name=".PanicMessagingService" android:exported="false">\n'
        '            <intent-filter>\n'
        '                <action android:name="com.google.firebase.MESSAGING_EVENT"/>\n'
        '            </intent-filter>\n'
        '        </service>\n'
        '        <service android:name=".PanicAlarmService" android:exported="false"\n'
        '            android:foregroundServiceType="mediaPlayback"/>\n'
        '        <activity android:name=".PanicAlarmActivity"\n'
        '            android:exported="false"\n'
        '            android:showWhenLocked="true"\n'
        '            android:turnScreenOn="true"\n'
        '            android:launchMode="singleTop"\n'
        '            android:excludeFromRecents="true"\n'
        '            android:taskAffinity="com.saasdag.panic"\n'
        '            android:theme="@android:style/Theme.Material.NoActionBar.Fullscreen"/>\n'
        '    </application>'
    )
    text = text.replace("    </application>", block, 1)

# Servicio de turno activo (notificación fija "Turno activo en Sitio X"). Ver DutyService.kt.
if "DutyService" not in text:
    text = text.replace(
        '        <activity android:name=".PanicAlarmActivity"',
        '        <service android:name=".DutyService" android:exported="false"\n'
        '            android:foregroundServiceType="specialUse|location">\n'
        '            <property android:name="android.app.PROPERTY_SPECIAL_USE_FGS_SUBTYPE"\n'
        '                android:value="Mantener activa la app del guarda durante su turno (envío de registros y alarma de pánico)"/>\n'
        '        </service>\n'
        '        <activity android:name=".PanicAlarmActivity"', 1)

# El servicio de turno ya existía solo como "specialUse": se le agrega el tipo ubicación (GPS con pantalla apagada).
text = text.replace('android:name=".DutyService" android:exported="false"\n            android:foregroundServiceType="specialUse">',
                    'android:name=".DutyService" android:exported="false"\n            android:foregroundServiceType="specialUse|location">')

# Llamar al supervisor con un toque (Android 11+ exige declarar la intención de marcar).
if "android.intent.action.DIAL" not in text:
    dial = (
        '        <intent>\n            <action android:name="android.intent.action.DIAL"/>\n'
        '            <data android:scheme="tel"/>\n        </intent>\n'
    )
    if "</queries>" in text:
        text = text.replace("</queries>", dial + "    </queries>", 1)
    else:
        text = text.replace("</manifest>", "    <queries>\n" + dial + "    </queries>\n</manifest>", 1)

if "login-callback" not in text:
    intent = (
        '<intent-filter>\n'
        '                <action android:name="android.intent.action.VIEW"/>\n'
        '                <category android:name="android.intent.category.DEFAULT"/>\n'
        '                <category android:name="android.intent.category.BROWSABLE"/>\n'
        '                <data android:scheme="com.saasdag.app" android:host="login-callback"/>\n'
        '            </intent-filter>\n'
        '        </activity>'
    )
    text = text.replace("</activity>", intent, 1)

# STAGING=1 (solo el CI de staging): otro paquete, nombre y retorno de Google para instalarlo
# junto a la app real sin pisarla. Sin esa variable, no cambia nada (app real).
staging = os.environ.get("STAGING") == "1"
if staging:
    text = text.replace('android:scheme="com.saasdag.app"', 'android:scheme="com.saasdag.staging"')
    gradle = pathlib.Path("android/app/build.gradle.kts")
    g = gradle.read_text()
    g = g.replace('applicationId = "com.saasdag.saas_dag_app"', 'applicationId = "com.saasdag.saas_dag_app.staging"')
    gradle.write_text(g)
text = re.sub(r'android:label="[^"]*"', 'android:label="%s"' % ("SaaS-DAG PRUEBAS" if staging else "SaaS-DAG"), text, count=1)
manifest.write_text(text)

# Ícono del APK de pruebas: naranja con una franja, para no confundirlo con la app real en el mismo teléfono.
if staging:
    from PIL import Image, ImageDraw  # el paso del CI instala Pillow

    for icon in pathlib.Path("android/app/src/main/res").glob("mipmap-*/ic_launcher*.png"):
        img = Image.open(icon).convert("RGBA")
        w, h = img.size
        out = Image.new("RGBA", img.size, (245, 124, 0, 255))  # fondo naranja entero
        out.alpha_composite(img)
        draw = ImageDraw.Draw(out)
        draw.rectangle([0, int(h * 0.74), w, h], fill=(183, 28, 28, 255))  # franja roja abajo
        out.save(icon)

# Lector de placas y DPI (ML Kit): solo se usa el alfabeto latino. R8 se queja de los otros
# alfabetos que el plugin menciona pero no trae; se le dice que no los busque.
rules = pathlib.Path("android/app/proguard-rules.pro")
needed = [
    "-dontwarn com.google.mlkit.vision.text.chinese.**",
    "-dontwarn com.google.mlkit.vision.text.devanagari.**",
    "-dontwarn com.google.mlkit.vision.text.japanese.**",
    "-dontwarn com.google.mlkit.vision.text.korean.**",
]
current = rules.read_text() if rules.exists() else ""
missing = [r for r in needed if r not in current]
if missing:
    rules.write_text(current + ("" if current.endswith("\n") or not current else "\n") + "\n".join(missing) + "\n")

index = pathlib.Path("web/index.html")
if index.exists():
    html = index.read_text()
    html = re.sub(r"<title>.*?</title>", "<title>SaaS-DAG</title>", html, count=1)
    index.write_text(html)

print("Android/web ajustados")
