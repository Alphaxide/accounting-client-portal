package com.ledgerly.ledgerly_mobile

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.net.Uri
import android.util.Base64
import android.view.View
import android.webkit.CookieManager
import android.webkit.ValueCallback
import android.webkit.WebChromeClient
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.Toast
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory
import org.json.JSONObject
import org.json.JSONTokener

class MainActivity : FlutterActivity() {
    private var picker: ValueCallback<Array<Uri>>? = null
    private var download: ByteArray? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        flutterEngine.platformViewsController.registry.registerViewFactory(
            "ledgerly/portal",
            object : PlatformViewFactory(StandardMessageCodec.INSTANCE) {
                override fun create(context: Context, viewId: Int, args: Any?): PlatformView {
                    val address = (args as? Map<*, *>)?.get("url") as? String ?: ""
                    return PortalView(context, this@MainActivity, messenger, viewId, Uri.parse(address))
                }
            }
        )
    }

    fun selectFiles(callback: ValueCallback<Array<Uri>>, params: WebChromeClient.FileChooserParams): Boolean {
        picker?.onReceiveValue(null)
        picker = callback
        return try {
            startActivityForResult(params.createIntent(), SELECT_FILES)
            true
        } catch (_: ActivityNotFoundException) {
            picker = null
            callback.onReceiveValue(null)
            true
        }
    }

    fun saveExport(bytes: ByteArray, filename: String) {
        if (download != null) return
        download = bytes
        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT)
            .addCategory(Intent.CATEGORY_OPENABLE)
            .setType(if (filename.endsWith(".csv")) "text/csv" else "application/json")
            .putExtra(Intent.EXTRA_TITLE, filename)
        try {
            startActivityForResult(intent, SAVE_EXPORT)
        } catch (_: ActivityNotFoundException) {
            download = null
            Toast.makeText(this, "No file app is available to save the export.", Toast.LENGTH_LONG).show()
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        when (requestCode) {
            SELECT_FILES -> {
                picker?.onReceiveValue(WebChromeClient.FileChooserParams.parseResult(resultCode, data))
                picker = null
            }
            SAVE_EXPORT -> {
                val bytes = download
                download = null
                val uri = data?.data
                if (resultCode == Activity.RESULT_OK && bytes != null && uri != null) {
                    try {
                        checkNotNull(contentResolver.openOutputStream(uri)).use { it.write(bytes) }
                    } catch (_: Exception) {
                        Toast.makeText(this, "The export could not be saved.", Toast.LENGTH_LONG).show()
                    }
                }
            }
        }
    }

    companion object {
        private const val SELECT_FILES = 221
        private const val SAVE_EXPORT = 222
    }
}

private class PortalView(
    context: Context,
    private val activity: MainActivity,
    messenger: BinaryMessenger,
    viewId: Int,
    private val portal: Uri,
) : PlatformView {
    private val web = WebView(context)
    private val channel = MethodChannel(messenger, "ledgerly/portal/$viewId")

    init {
        web.settings.apply {
            javaScriptEnabled = true
            domStorageEnabled = true
            allowFileAccess = false
            mixedContentMode = WebSettings.MIXED_CONTENT_NEVER_ALLOW
        }
        CookieManager.getInstance().setAcceptThirdPartyCookies(web, false)
        web.webViewClient = object : WebViewClient() {
            override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean {
                if (!request.isForMainFrame || samePortal(request.url)) return false
                val signedDownload = request.url.path?.startsWith("/storage/v1/object/sign/compliance-evidence/") == true &&
                    request.url.getQueryParameter("token") != null && request.url.getQueryParameter("download") != null
                if (request.url.scheme == "https" && (request.hasGesture() || signedDownload)) openExternal(request.url)
                return true
            }

            override fun onPageStarted(view: WebView, url: String?, favicon: Bitmap?) {
                if (url != null && !samePortal(Uri.parse(url))) view.stopLoading()
            }

            override fun onReceivedError(view: WebView, request: WebResourceRequest, error: WebResourceError) {
                if (request.isForMainFrame) {
                    Toast.makeText(activity, "The portal could not load. Check your connection and reopen Ledgerly.", Toast.LENGTH_LONG).show()
                }
            }
        }
        web.webChromeClient = object : WebChromeClient() {
            override fun onShowFileChooser(view: WebView, callback: ValueCallback<Array<Uri>>, params: FileChooserParams): Boolean {
                return activity.selectFiles(callback, params)
            }
        }
        web.setDownloadListener { url, _, disposition, mime, _ ->
            val target = Uri.parse(url)
            if (target.scheme == "blob" && samePortal(Uri.parse(url.removePrefix("blob:")))) {
                saveBlob(url, disposition, mime)
            } else if (target.scheme == "https") {
                openExternal(target)
            }
        }
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "back" -> {
                    val canGoBack = web.canGoBack()
                    if (canGoBack) web.goBack()
                    result.success(canGoBack)
                }
                else -> result.notImplemented()
            }
        }
        if (portal.scheme == "https" && portal.host != null && portal.userInfo == null) web.loadUrl(portal.toString())
    }

    private fun samePortal(uri: Uri): Boolean =
        uri.scheme == "https" && uri.host.equals(portal.host, ignoreCase = true) &&
            (if (uri.port == -1) 443 else uri.port) == (if (portal.port == -1) 443 else portal.port)

    private fun openExternal(uri: Uri) {
        try {
            activity.startActivity(Intent(Intent.ACTION_VIEW, uri).addCategory(Intent.CATEGORY_BROWSABLE))
        } catch (_: ActivityNotFoundException) {
            Toast.makeText(activity, "No browser is available to open this link.", Toast.LENGTH_LONG).show()
        }
    }

    private fun saveBlob(url: String, disposition: String?, mime: String?) {
        val defaultName = if (mime?.contains("csv") == true) "ledgerly-export.csv" else "ledgerly-export.json"
        val suggested = Regex("""filename="?([A-Za-z0-9._-]+)""").find(disposition.orEmpty())?.groupValues?.get(1)
        // Keep the data in the current WebView and pass it to the system file picker.
        val script = """
            (function() {
              window.ledgerlyExport = null;
              fetch(${JSONObject.quote(url)}).then(response => response.blob()).then(blob => {
                if (blob.size > 10000000) { window.ledgerlyExport = ''; return; }
                const reader = new FileReader();
                reader.onload = () => { window.ledgerlyExport = reader.result.split(',')[1]; };
                reader.readAsDataURL(blob);
              }).catch(() => { window.ledgerlyExport = ''; });
            })()
        """.trimIndent()
        web.evaluateJavascript(script) { readExport(suggested ?: defaultName, 20) }
    }

    private fun readExport(filename: String, attempts: Int) {
        web.evaluateJavascript("window.ledgerlyExport") { encoded ->
            val payload = JSONTokener(encoded ?: "null").nextValue() as? String
            if (payload == null && attempts > 0) {
                web.postDelayed({ readExport(filename, attempts - 1) }, 100)
            } else if (!payload.isNullOrEmpty()) {
                web.evaluateJavascript("delete window.ledgerlyExport", null)
                activity.saveExport(Base64.decode(payload, Base64.DEFAULT), filename)
            } else {
                Toast.makeText(activity, "The export could not be saved.", Toast.LENGTH_LONG).show()
            }
        }
    }

    override fun getView(): View = web

    override fun dispose() {
        channel.setMethodCallHandler(null)
        web.stopLoading()
        web.destroy()
    }
}
