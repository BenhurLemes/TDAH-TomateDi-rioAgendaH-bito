package io.github.benhurlemes.tdah_app

import android.content.Intent
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // Atualização: abre o instalador do Android com o APK baixado do GitHub.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "tdah/atualizacao")
            .setMethodCallHandler { call, result ->
                if (call.method == "abrirArquivo") {
                    abrirArquivo(call.argument<String>("caminho")!!, call.argument<String>("tipo")!!, result)
                    return@setMethodCallHandler
                }
                if (call.method != "instalarApk") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                try {
                    val apk = File(call.argument<String>("caminho")!!)
                    val uri = FileProvider.getUriForFile(
                        this, "$packageName.atualizacao", apk
                    )
                    val intent = Intent(Intent.ACTION_VIEW)
                        .setDataAndType(uri, "application/vnd.android.package-archive")
                        .addFlags(
                            Intent.FLAG_GRANT_READ_URI_PERMISSION or
                                Intent.FLAG_ACTIVITY_NEW_TASK
                        )
                    startActivity(intent)
                    result.success(null)
                } catch (e: Exception) {
                    result.error("instalar", e.message, null)
                }
            }
    }

    /** Quadros: abre um anexo de cartão com o app que o Android escolher. */
    private fun abrirArquivo(caminho: String, tipo: String, result: MethodChannel.Result) {
        try {
            val uri = FileProvider.getUriForFile(this, "$packageName.atualizacao", File(caminho))
            val intent = Intent(Intent.ACTION_VIEW)
                .setDataAndType(uri, tipo)
                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
            startActivity(Intent.createChooser(intent, null).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            result.success(null)
        } catch (e: Exception) {
            result.error("abrir", e.message, null)
        }
    }
}
