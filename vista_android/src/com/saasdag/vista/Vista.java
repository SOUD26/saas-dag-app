package com.saasdag.vista;

import android.app.Activity;
import android.graphics.Insets;
import android.net.Uri;
import android.net.http.SslError;
import android.os.Build;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup.LayoutParams;
import android.view.WindowInsets;
import android.webkit.RenderProcessGoneDetail;
import android.webkit.SslErrorHandler;
import android.webkit.WebResourceError;
import android.webkit.WebResourceRequest;
import android.webkit.WebResourceResponse;
import android.webkit.WebSettings;
import android.webkit.WebView;
import android.webkit.WebViewClient;
import android.widget.Button;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.TextView;
import android.window.OnBackInvokedDispatcher;

import java.util.function.Consumer;

/**
 * La vista de prueba como app: una ventana a su página y nada más (docs/disenos/vista-apk.md). No guarda, no avisa y no corre
 * con la pantalla apagada.
 */
public final class Vista extends Activity {
    /** Cuánto se espera a que la página aparezca antes de avisar: lo mismo que cualquier consulta de la app. */
    private static final long TOPE_MS = 25_000;
    private static final long CADA_MS = 500;

    private final Handler reloj = new Handler(Looper.getMainLooper());
    private FrameLayout raiz;
    private WebView web;
    private LinearLayout aviso;
    private TextView titulo, detalle;
    private Button reintentar;
    private boolean fallo, dibuja;

    @Override
    protected void onCreate(Bundle b) {
        super.onCreate(b);
        raiz = new FrameLayout(this);
        // Las franjas de arriba y los campos de la entrada no quedan debajo de la barra del teléfono ni del teclado.
        raiz.setOnApplyWindowInsetsListener((v, i) -> {
            if (Build.VERSION.SDK_INT >= 30) {
                Insets n = i.getInsets(WindowInsets.Type.systemBars() | WindowInsets.Type.displayCutout() | WindowInsets.Type.ime());
                v.setPadding(n.left, n.top, n.right, n.bottom);
                return WindowInsets.CONSUMED;
            }
            v.setPadding(i.getSystemWindowInsetLeft(), i.getSystemWindowInsetTop(), i.getSystemWindowInsetRight(), i.getSystemWindowInsetBottom());
            return i.consumeSystemWindowInsets();
        });
        raiz.setBackgroundResource(R.color.tinta); // detrás de la barra del teléfono, el color de la franja
        ponerAviso();
        setContentView(raiz);
        if (Build.VERSION.SDK_INT >= 33) {
            getOnBackInvokedDispatcher().registerOnBackInvokedCallback(OnBackInvokedDispatcher.PRIORITY_DEFAULT, this::atras);
        }
        abrir();
    }

    private void abrir() {
        fallo = false;
        dibuja = false;
        soltar();
        web = new WebView(this);
        web.setBackgroundColor(getColor(R.color.fondo));
        WebSettings s = web.getSettings();
        s.setJavaScriptEnabled(true);
        s.setDomStorageEnabled(true); // la sesión de la base de pruebas
        s.setAllowFileAccess(false);
        s.setAllowContentAccess(false);
        s.setTextZoom(100); // la página ya trae sus tamaños
        web.setWebViewClient(new Cliente());
        raiz.addView(web, 0, new FrameLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT));
        titulo.setText(R.string.abriendo);
        detalle.setVisibility(View.GONE);
        reintentar.setVisibility(View.GONE);
        aviso.setVisibility(View.VISIBLE);
        web.loadUrl(Direccion.URL);
        reloj.postDelayed(() -> avisar(R.string.sin_internet), TOPE_MS);
        esperar();
    }

    private void soltar() {
        reloj.removeCallbacksAndMessages(null);
        if (web == null) return;
        raiz.removeView(web);
        web.destroy();
        web = null;
    }

    /**
     * El aviso se quita cuando la página ya dibuja, no cuando llegó su primer archivo. Si pasa el tope lo dice y ofrece Reintentar,
     * pero no la corta: con señal lenta, cuando termina de llegar se abre sola.
     */
    private void esperar() {
        preguntar("!!document.querySelector('flutter-view')", si -> {
            if (!si) return;
            dibuja = true;
            reloj.removeCallbacksAndMessages(null);
            aviso.setVisibility(View.GONE);
        });
        reloj.postDelayed(this::esperar, CADA_MS);
    }

    /** Le pregunta algo a la página que está abierta. Si mientras tanto se cayó o se volvió a abrir, la respuesta ya no cuenta. */
    private void preguntar(String que, Consumer<Boolean> respuesta) {
        WebView esta = web;
        esta.evaluateJavascript(que, r -> {
            if (esta == web && !fallo) respuesta.accept("true".equals(r));
        });
    }

    /** La página ya no va a abrir: hay que reintentar. */
    private void fallar(int queHacer) {
        fallo = true;
        reloj.removeCallbacksAndMessages(null);
        if (web != null) web.setVisibility(View.GONE);
        avisar(queHacer);
    }

    private void avisar(int queHacer) {
        titulo.setText(R.string.titulo_fallo);
        detalle.setText(queHacer);
        detalle.setVisibility(View.VISIBLE);
        reintentar.setVisibility(View.VISIBLE);
        aviso.setVisibility(View.VISIBLE);
    }

    /**
     * La página cierra lo que tenga abierto, de adentro hacia afuera, y dice si cerró algo (`vistaAtras`, en lib/vista/vista_atras_web.dart).
     * Si no quedaba nada, se sale de la app. También si no contesta: en un segundo mientras abre, y en cinco si ya estaba abierta, porque
     * un teléfono lento tarda más de un segundo en dibujar un sitio y ese atrás no puede cerrarla.
     */
    private void atras() {
        if (fallo) {
            finish();
            return;
        }
        Runnable salir = this::finish;
        reloj.postDelayed(salir, dibuja ? 5000 : 1000);
        preguntar("window.vistaAtras ? vistaAtras() : false", cerro -> {
            reloj.removeCallbacks(salir);
            if (!cerro) finish();
        });
    }

    @Override
    @SuppressWarnings("deprecation") // hasta Android 12
    public void onBackPressed() {
        atras();
    }

    @Override
    protected void onPause() {
        if (web != null) web.onPause(); // tapada no pide nada
        super.onPause();
    }

    @Override
    protected void onResume() {
        super.onResume();
        if (web != null) web.onResume();
    }

    @Override
    protected void onDestroy() {
        soltar();
        super.onDestroy();
    }

    private static boolean esDeLaVista(Uri u) {
        Uri casa = Uri.parse(Direccion.URL);
        return casa.getScheme().equals(u.getScheme()) && casa.getAuthority().equals(u.getAuthority());
    }

    private final class Cliente extends WebViewClient {
        @Override
        public boolean shouldOverrideUrlLoading(WebView v, WebResourceRequest q) {
            return !esDeLaVista(q.getUrl()); // ninguna otra página se abre aquí
        }

        @Override
        public void onReceivedError(WebView v, WebResourceRequest q, WebResourceError e) {
            siHaceFalta(v, q);
        }

        @Override
        public void onReceivedHttpError(WebView v, WebResourceRequest q, WebResourceResponse r) {
            siHaceFalta(v, q);
        }

        @Override
        public void onReceivedSslError(WebView v, SslErrorHandler h, SslError e) {
            h.cancel();
            if (v == web && esDeLaVista(Uri.parse(e.getUrl()))) fallar(R.string.sin_internet);
        }

        @Override
        public boolean onRenderProcessGone(WebView v, RenderProcessGoneDetail d) {
            if (v == web) {
                soltar(); // una página caída no se puede volver a usar
                fallar(R.string.se_cerro);
            }
            return true;
        }

        /** Sin la página o sin su programa no hay nada que ver; lo demás (mapa, base) lo avisa la propia página. */
        private void siHaceFalta(WebView v, WebResourceRequest q) {
            String ruta = String.valueOf(q.getUrl().getPath());
            boolean programa = esDeLaVista(q.getUrl()) && (ruta.endsWith("/flutter_bootstrap.js") || ruta.endsWith("/main.dart.js") || ruta.contains("/canvaskit/"));
            if (v == web && (q.isForMainFrame() || programa)) fallar(R.string.sin_internet);
        }
    }

    private void ponerAviso() {
        float d = getResources().getDisplayMetrics().density;
        int borde = Math.round(24 * d);
        aviso = new LinearLayout(this);
        aviso.setOrientation(LinearLayout.VERTICAL);
        aviso.setGravity(Gravity.CENTER);
        aviso.setPadding(borde, borde, borde, borde);
        aviso.setBackgroundResource(R.color.fondo);
        titulo = texto(22, R.color.tinta);
        detalle = texto(16, R.color.apagado);
        detalle.setPadding(0, borde / 2, 0, borde);
        reintentar = new Button(this);
        reintentar.setText(R.string.reintentar);
        reintentar.setAllCaps(false);
        reintentar.setMinHeight(Math.round(48 * d));
        reintentar.setOnClickListener(v -> abrir());
        aviso.addView(titulo);
        aviso.addView(detalle);
        aviso.addView(reintentar, new LinearLayout.LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT));
        raiz.addView(aviso, new FrameLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT));
    }

    private TextView texto(int tamano, int color) {
        TextView t = new TextView(this);
        t.setTextSize(tamano);
        t.setTextColor(getColor(color));
        t.setGravity(Gravity.CENTER);
        return t;
    }
}
