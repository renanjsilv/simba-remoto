package com.simba.simba_remoto

import android.Manifest
import android.content.ActivityNotFoundException
import android.content.ClipboardManager
import android.content.Context
import android.provider.OpenableColumns
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.ImageDecoder
import java.io.ByteArrayOutputStream
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import java.io.File
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var fotoPendente: MethodChannel.Result? = null
    private var arquivosPendente: MethodChannel.Result? = null
    private var criarPendente: MethodChannel.Result? = null

    override fun onResume() {
        super.onResume()
        ServicoArquivos.acertar(this)
        PedidoArquivos.retomar(this)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "simba/segundo_plano")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "iniciar" -> {
                        pedirNotificacao()
                        val i = Intent(this, ServicoConexao::class.java)
                            .putExtra("pc", call.argument<String>("pc") ?: "PC")
                        if (Build.VERSION.SDK_INT >= 26) startForegroundService(i) else startService(i)
                        result.success(true)
                    }
                    "parar" -> {
                        stopService(Intent(this, ServicoConexao::class.java))
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }
        // atualização do app: versão instalada, permissão de instalar e instalador do Android
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "simba/atualizar")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "versao" -> result.success(packageManager.getPackageInfo(packageName, 0).versionName)
                    "aparelho" -> {
                        val fab = Build.MANUFACTURER.replaceFirstChar { it.uppercase() }
                        val mod = Build.MODEL
                        result.success(if (mod.startsWith(fab, ignoreCase = true)) mod else "$fab $mod")
                    }
                    "escolherFoto" -> {
                        fotoPendente?.success(null)
                        fotoPendente = result
                        startActivityForResult(Intent(Intent.ACTION_GET_CONTENT).setType("image/*")
                            .addCategory(Intent.CATEGORY_OPENABLE), PEDIDO_FOTO)
                    }
                    "podeInstalar" -> result.success(
                        Build.VERSION.SDK_INT < 26 || packageManager.canRequestPackageInstalls())
                    "abrirPermissao" -> {
                        if (Build.VERSION.SDK_INT >= 26) {
                            startActivity(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                                Uri.parse("package:$packageName")))
                        }
                        result.success(true)
                    }
                    "pasta" -> {
                        val d = File(cacheDir, "atualizacoes")
                        d.mkdirs()
                        // APKs de versões antigas não ficam ocupando espaço
                        d.listFiles()?.forEach { it.delete() }
                        result.success(d.absolutePath)
                    }
                    "instalar" -> {
                        val f = File(call.argument<String>("caminho") ?: "")
                        val uri = FileProvider.getUriForFile(this, "$packageName.arquivos", f)
                        startActivity(Intent(Intent.ACTION_VIEW)
                            .setDataAndType(uri, "application/vnd.android.package-archive")
                            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK))
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }
        // aba Arquivos: aparecer na rede, pastas, permissões e o que veio de "Compartilhar"
        val canal = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "simba/rede")
        canalRede = canal
        canal.setMethodCallHandler { call, result ->
            val e = RedeArquivos.Estado(this)
            when (call.method) {
                "estado" -> result.success(mapOf(
                    "id" to RedeArquivos.id(), "ligado" to e.ligado, "acesso" to temAcesso(), "pastas" to e.escolhidas.toList(),
                    "todas" to RedeArquivos.todas().keys.toList(),
                    "liberados" to e.liberados().let { l -> l.keys().asSequence().map { k ->
                        val d = l.getJSONObject(k)
                        mapOf("id" to k, "nome" to d.optString("nome"), "so" to d.optString("so"), "gravar" to d.optBoolean("gravar"))
                    }.toList() }))
                "ligar" -> {
                    val v = call.argument<Boolean>("v") == true
                    if (v) pedirNotificacao()
                    e.ligado = v
                    ServicoArquivos.acertar(this)
                    result.success(true)
                }
                "pastas" -> { e.escolhidas = (call.argument<List<String>>("v") ?: emptyList()).toSet(); result.success(true) }
                "tirar" -> { e.tirar(call.argument<String>("id") ?: ""); result.success(true) }
                "pedirAcesso" -> { pedirAcesso(); result.success(true) }
                // copia os compartilhados para o cache e devolve a lista (uma vez só)
                "compartilhados" -> {
                    val uris = compartilhados
                    compartilhados = emptyList()
                    if (uris.isEmpty()) result.success(null) else Thread {
                        val l = try { copiarEscolhidos(uris) } catch (x: Exception) { null }
                        runOnUiThread { result.success(l) }
                    }.start()
                }
                "abaInicial" -> { result.success(intent?.getStringExtra("aba")); intent?.removeExtra("aba") }
                // tem de ser o cacheDir: é a única pasta que o FileProvider entrega (o temp do Dart é o code_cache)
                "pastaBaixados" -> result.success(File(cacheDir, "baixados").path)
                "abrirArquivo" -> {
                    val f = File(call.argument<String>("caminho") ?: "")
                    val tipo = android.webkit.MimeTypeMap.getSingleton().getMimeTypeFromExtension(f.extension.lowercase()) ?: "*/*"
                    try {
                        startActivity(Intent(Intent.ACTION_VIEW)
                            .setDataAndType(FileProvider.getUriForFile(this, "$packageName.arquivos", f), tipo)
                            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION))
                        result.success(true)
                    } catch (x: ActivityNotFoundException) {
                        result.success(false)
                    } catch (x: Exception) {
                        android.util.Log.e("SimbaRemoto", "abrir arquivo", x)
                        result.error("abrir", x.message, null)
                    }
                }
                // o arquivo baixado vai para Download/Simba Remoto
                "salvarBaixado" -> {
                    val f = File(call.argument<String>("caminho") ?: "")
                    Thread {
                        val r = try { salvarEmDownloads(f) } catch (x: Exception) { null }
                        f.delete()
                        runOnUiThread { result.success(r) }
                    }.start()
                }
                else -> result.notImplemented()
            }
        }
        receberCompartilhado(intent)
        // área de transferência e arquivos trocados com o computador
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "simba/arquivos")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "escolher" -> {
                        arquivosPendente?.success(null)
                        arquivosPendente = result
                        try {
                            startActivityForResult(Intent(Intent.ACTION_OPEN_DOCUMENT).setType("*/*")
                                .addCategory(Intent.CATEGORY_OPENABLE)
                                .putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true), PEDIDO_ARQUIVOS)
                        } catch (e: ActivityNotFoundException) {
                            arquivosPendente = null
                            result.success(null)
                        }
                    }
                    // a pessoa escolhe onde salvar (e pode mudar o nome); devolve [uri, nome] ou null
                    "criarDocumento" -> {
                        criarPendente?.success(null)
                        criarPendente = result
                        val nome = call.argument<String>("nome") ?: "arquivo"
                        val tipo = android.webkit.MimeTypeMap.getSingleton()
                            .getMimeTypeFromExtension(nome.substringAfterLast('.', "").lowercase()) ?: "application/octet-stream"
                        try {
                            startActivityForResult(Intent(Intent.ACTION_CREATE_DOCUMENT)
                                .addCategory(Intent.CATEGORY_OPENABLE).setType(tipo)
                                .putExtra(Intent.EXTRA_TITLE, nome), PEDIDO_CRIAR)
                        } catch (e: ActivityNotFoundException) {
                            criarPendente = null
                            result.success(null)
                        }
                    }
                    "copiarPara" -> {
                        val f = File(call.argument<String>("caminho") ?: "")
                        val uri = Uri.parse(call.argument<String>("uri") ?: "")
                        Thread {
                            val ok = try {
                                contentResolver.openOutputStream(uri, "wt")!!.use { o -> f.inputStream().use { it.copyTo(o) } }
                                true
                            } catch (e: Exception) { false }
                            f.delete()
                            runOnUiThread { result.success(ok) }
                        }.start()
                    }
                    "apagarDocumento" -> {
                        try { android.provider.DocumentsContract.deleteDocument(contentResolver,
                            Uri.parse(call.argument<String>("uri") ?: "")) } catch (e: Exception) {}
                        result.success(true)
                    }
                    "pastaTemporaria" -> {
                        val d = File(cacheDir, "transferencias")
                        d.mkdirs()
                        result.success(d.absolutePath)
                    }
                    "abrir" -> {
                        val uri = Uri.parse(call.argument<String>("uri") ?: "")
                        val tipo = contentResolver.getType(uri) ?: "*/*"
                        try {
                            startActivity(Intent(Intent.ACTION_VIEW).setDataAndType(uri, tipo)
                                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK))
                            result.success(true)
                        } catch (e: ActivityNotFoundException) {
                            result.success(false)
                        }
                    }
                    // quando o texto copiado mudou (sem ler o conteúdo: ler mostra aviso no Android 12+)
                    "carimboArea" -> {
                        val cm = getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
                        val d = try { cm.primaryClipDescription } catch (e: Exception) { null }
                        result.success(when {
                            d == null || !(d.hasMimeType("text/*")) -> 0L
                            Build.VERSION.SDK_INT >= 26 -> d.timestamp
                            else -> -1L
                        })
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private var canalRede: MethodChannel? = null
    private var compartilhados: List<Uri> = emptyList()

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        receberCompartilhado(intent)
        if (compartilhados.isNotEmpty() || intent.hasExtra("aba")) canalRede?.invokeMethod("chegou", null)
    }

    @Suppress("DEPRECATION")
    private fun receberCompartilhado(i: Intent?) {
        // reaberto pelos recentes: o intent antigo não vale de novo
        if (i == null || i.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0) return
        val uris = when (i.action) {
            Intent.ACTION_SEND -> listOfNotNull(i.getParcelableExtra<Uri>(Intent.EXTRA_STREAM))
            Intent.ACTION_SEND_MULTIPLE -> i.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM) ?: emptyList()
            else -> return
        }
        // só content:// de outros apps: file:// ou o nosso próprio provedor fariam o app entregar arquivos internos
        compartilhados = uris.filter { it.scheme == "content" && it.authority != "$packageName.arquivos" }
        i.action = Intent.ACTION_MAIN
    }

    private fun temAcesso() = if (Build.VERSION.SDK_INT >= 30) android.os.Environment.isExternalStorageManager()
        else checkSelfPermission(Manifest.permission.WRITE_EXTERNAL_STORAGE) == PackageManager.PERMISSION_GRANTED

    private fun pedirAcesso() {
        if (Build.VERSION.SDK_INT < 30) {
            requestPermissions(arrayOf(Manifest.permission.READ_EXTERNAL_STORAGE, Manifest.permission.WRITE_EXTERNAL_STORAGE), 2)
            return
        }
        try {
            startActivity(Intent(Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION, Uri.parse("package:$packageName")))
        } catch (e: ActivityNotFoundException) {
            startActivity(Intent(Settings.ACTION_MANAGE_ALL_FILES_ACCESS_PERMISSION))
        }
    }

    /** Download/Simba Remoto sem precisar de permissão (MediaStore no Android 10+). Devolve o nome final. */
    private fun salvarEmDownloads(f: File): String {
        if (Build.VERSION.SDK_INT >= 29) {
            val tipo = android.webkit.MimeTypeMap.getSingleton().getMimeTypeFromExtension(f.extension.lowercase()) ?: "application/octet-stream"
            val v = android.content.ContentValues().apply {
                put(android.provider.MediaStore.Downloads.DISPLAY_NAME, f.name)
                put(android.provider.MediaStore.Downloads.MIME_TYPE, tipo)
                put(android.provider.MediaStore.Downloads.RELATIVE_PATH, "Download/Simba Remoto")
                put(android.provider.MediaStore.Downloads.IS_PENDING, 1)
            }
            val uri = contentResolver.insert(android.provider.MediaStore.Downloads.EXTERNAL_CONTENT_URI, v)!!
            try {
                contentResolver.openOutputStream(uri)!!.use { o -> f.inputStream().use { it.copyTo(o, 256 * 1024) } }
            } catch (e: Exception) {
                contentResolver.delete(uri, null, null)
                throw e
            }
            contentResolver.update(uri, android.content.ContentValues().apply { put(android.provider.MediaStore.Downloads.IS_PENDING, 0) }, null, null)
        } else {
            val d = File(android.os.Environment.getExternalStoragePublicDirectory(android.os.Environment.DIRECTORY_DOWNLOADS), "Simba Remoto")
            d.mkdirs()
            var alvo = File(d, f.name)
            var n = 2
            while (alvo.exists()) alvo = File(d, "${f.nameWithoutExtension} (${n++}).${f.extension}")
            f.copyTo(alvo)
        }
        return f.name
    }

    /** Copia o que a pessoa escolheu para o cache (o envio lê de lá em pedaços). */
    private fun copiarEscolhidos(uris: List<Uri>): List<Map<String, Any>> {
        val d = File(cacheDir, "transferencias/envio")
        d.mkdirs()
        d.listFiles()?.forEach { it.delete() }
        val saida = mutableListOf<Map<String, Any>>()
        for ((i, uri) in uris.withIndex()) {
            var nome = "arquivo"
            contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use {
                if (it.moveToFirst()) nome = it.getString(0) ?: nome
            }
            val dest = File(d, "$i-" + nome.replace('/', '_'))
            contentResolver.openInputStream(uri)?.use { inp -> dest.outputStream().use { inp.copyTo(it) } } ?: continue
            saida.add(mapOf("caminho" to dest.absolutePath, "nome" to nome, "tam" to dest.length()))
        }
        return saida
    }

    @Deprecated("API antiga, mas basta para um único seletor de imagem")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == PEDIDO_CRIAR) {
            val r = criarPendente ?: return
            criarPendente = null
            val uri = data?.data
            if (resultCode != RESULT_OK || uri == null) {
                r.success(null)
                return
            }
            var nome = uri.lastPathSegment ?: "arquivo"
            try {
                contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use {
                    if (it.moveToFirst()) nome = it.getString(0) ?: nome
                }
            } catch (e: Exception) {}
            r.success(listOf(uri.toString(), nome))
            return
        }
        if (requestCode == PEDIDO_ARQUIVOS) {
            val r = arquivosPendente ?: return
            arquivosPendente = null
            val uris = mutableListOf<Uri>()
            data?.clipData?.let { c -> for (i in 0 until c.itemCount) uris.add(c.getItemAt(i).uri) }
            if (uris.isEmpty()) data?.data?.let { uris.add(it) }
            if (resultCode != RESULT_OK || uris.isEmpty()) {
                r.success(null)
                return
            }
            Thread {
                val lista = try { copiarEscolhidos(uris) } catch (e: Exception) { null }
                runOnUiThread { r.success(lista) }
            }.start()
            return
        }
        if (requestCode != PEDIDO_FOTO) return
        val r = fotoPendente ?: return
        fotoPendente = null
        val uri = data?.data
        if (resultCode != RESULT_OK || uri == null) {
            r.success(null)
            return
        }
        Thread {
            val png = try { recortar(uri) } catch (e: Exception) { null }
            runOnUiThread { r.success(png) }
        }.start()
    }

    /** Recorte quadrado no centro, 96x96, PNG: é o que vai na janela de aceite do computador. */
    private fun recortar(uri: Uri): ByteArray {
        val bmp: Bitmap = if (Build.VERSION.SDK_INT >= 28) {
            ImageDecoder.decodeBitmap(ImageDecoder.createSource(contentResolver, uri)) { d, info, _ ->
                val m = minOf(info.size.width, info.size.height)
                if (m > 512) d.setTargetSampleSize(m / 512)
                d.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
            }
        } else {
            contentResolver.openInputStream(uri).use { BitmapFactory.decodeStream(it) }
        }
        val lado = minOf(bmp.width, bmp.height)
        val q = Bitmap.createBitmap(bmp, (bmp.width - lado) / 2, (bmp.height - lado) / 2, lado, lado)
        val p = Bitmap.createScaledBitmap(q, 96, 96, true)
        val out = ByteArrayOutputStream()
        p.compress(Bitmap.CompressFormat.PNG, 100, out)
        return out.toByteArray()
    }

    companion object {
        private const val PEDIDO_FOTO = 4271
        private const val PEDIDO_ARQUIVOS = 4272
        private const val PEDIDO_CRIAR = 4273
    }

    private fun pedirNotificacao() {
        if (Build.VERSION.SDK_INT >= 33 &&
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
            requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 1)
        }
    }
}
