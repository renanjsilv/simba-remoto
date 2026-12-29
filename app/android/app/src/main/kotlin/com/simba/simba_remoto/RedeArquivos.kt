package com.simba.simba_remoto

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Color
import android.graphics.Matrix
import android.graphics.pdf.PdfRenderer
import android.media.ExifInterface
import android.media.MediaScannerConnection
import android.media.ThumbnailUtils
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Environment
import android.os.ParcelFileDescriptor
import android.provider.MediaStore
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.system.ErrnoException
import android.system.Os
import android.system.OsConstants
import android.util.Base64
import android.util.Log
import android.webkit.MimeTypeMap
import org.json.JSONArray
import org.json.JSONObject
import java.io.BufferedInputStream
import java.io.File
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import java.io.RandomAccessFile
import java.net.DatagramPacket
import java.net.DatagramSocket
import java.net.Inet4Address
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.NetworkInterface
import java.net.ServerSocket
import java.net.Socket
import java.net.URLDecoder
import java.security.KeyPairGenerator
import java.security.KeyStore
import java.security.MessageDigest
import java.security.SecureRandom
import java.util.concurrent.Executors
import java.util.concurrent.Semaphore
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import javax.net.ssl.KeyManagerFactory
import javax.net.ssl.SSLContext
import javax.net.ssl.SSLSocket

/**
 * O lado do celular na troca de arquivos entre aparelhos da rede (espelho de pc/simba_remoto/rede.py;
 * ver PROTOCOLO.md): se anuncia por UDP e responde por HTTPS na porta 21120. Nada sai sem a ficha que a
 * pessoa liberou, só das pastas escolhidas, e ninguém apaga, renomeia ou substitui nada de longe.
 */
class RedeArquivos(private val ctx: Context, private val avisar: (String, File) -> Unit) {
    class Erro(val codigo: Int, motivo: String) : Exception(motivo)
    private class Item(val nome: String, val pasta: Boolean, val tam: Long, val quando: Long)
    class Quem(val nome: String, val gravar: Boolean)

    private val estado = Estado(ctx)
    private val sair = AtomicBoolean(false)
    private val fios = Executors.newCachedThreadPool()
    private val vagas = Semaphore(32)
    private val umPedido = Semaphore(1)
    private val castigo = HashMap<String, Long>()
    private var udp: DatagramSocket? = null
    private var tcp: ServerSocket? = null
    private var multicast: WifiManager.MulticastLock? = null

    fun iniciar() {
        val gerente = KeyManagerFactory.getInstance(KeyManagerFactory.getDefaultAlgorithm())
        gerente.init(cofre(), null)
        val ssl = SSLContext.getInstance("TLS").apply { init(gerente.keyManagers, null, null) }
        tcp = ServerSocket().apply { reuseAddress = true; bind(InetSocketAddress(PORTA), 32) }
        udp = DatagramSocket(null).apply { reuseAddress = true; broadcast = true; bind(InetSocketAddress(PORTA)) }
        // sem isto muitos aparelhos descartam o broadcast com a tela apagada
        val wm = ctx.applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
        multicast = wm.createMulticastLock("simba-remoto:arquivos").apply { setReferenceCounted(false); acquire() }
        fios.execute(::ouvir)
        fios.execute(::anunciarSempre)
        fios.execute {
            while (!sair.get()) {
                val s = try { tcp!!.accept() } catch (e: IOException) { if (sair.get()) break; Thread.sleep(200); continue }
                val ip = s.inetAddress
                if (!(ip.isSiteLocalAddress || ip.isLinkLocalAddress || ip.isLoopbackAddress) || !vagas.tryAcquire()) {
                    s.close()
                    continue
                }
                fios.execute {
                    try {
                        s.soTimeout = 15000
                        val t = ssl.socketFactory.createSocket(s, ip.hostAddress, s.port, true) as SSLSocket
                        t.useClientMode = false
                        t.enabledProtocols = t.supportedProtocols.filter { it == "TLSv1.2" || it == "TLSv1.3" }.toTypedArray()
                        t.startHandshake()
                        t.soTimeout = 90000
                        t.use {
                            val i = BufferedInputStream(it.inputStream, 64 * 1024)
                            // as miniaturas vêm às dezenas: abrir uma conexão segura para cada uma custaria mais que a imagem
                            while (atender(i, it.outputStream, ip.hostAddress ?: "")) t.soTimeout = 20000
                        }
                    } catch (e: Exception) {
                        Log.d(ETIQUETA, "conexão: $e")
                    } finally {
                        try { s.close() } catch (e: IOException) {}
                        vagas.release()
                    }
                }
            }
        }
    }

    fun parar() {
        val tchau = JSONObject().put("id", id()).put("tchau", 1)
        Thread {
            mandar("SRF1$tchau".toByteArray(), null)
            sair.set(true)
            udp?.close()
            try { tcp?.close() } catch (e: IOException) {}
        }.start()
        multicast?.let { if (it.isHeld) it.release() }
        fios.shutdown()
    }

    // ── achar e ser achado
    private fun cartao() = JSONObject().put("id", id()).put("n", nomeAparelho()).put("s", "android").put("p", PORTA).put("v", 1)

    private fun mandar(b: ByteArray, onde: InetSocketAddress?) {
        val alvos = if (onde != null) listOf(onde) else (difusoes() + InetAddress.getByName("255.255.255.255")).map { InetSocketAddress(it, PORTA) }
        for (a in alvos) try { udp?.send(DatagramPacket(b, b.size, a)) } catch (e: Exception) {}
    }

    private fun difusoes(): List<InetAddress> = try {
        NetworkInterface.getNetworkInterfaces().toList().filter { it.isUp && !it.isLoopback }
            .flatMap { it.interfaceAddresses }.mapNotNull { if (it.address is Inet4Address) it.broadcast else null }
    } catch (e: Exception) { emptyList() }

    private fun ouvir() {
        val b = ByteArray(4096)
        while (!sair.get()) {
            val p = DatagramPacket(b, b.size)
            try { udp!!.receive(p) } catch (e: IOException) { if (sair.get()) return; Thread.sleep(200); continue }
            if (p.length >= 4 && String(b, 0, 4, Charsets.ISO_8859_1) == "SRFQ")
                mandar("SRF1${cartao()}".toByteArray(), InetSocketAddress(p.address, p.port))
        }
    }

    private fun anunciarSempre() {
        var n = 0
        while (!sair.get()) {
            mandar("SRF1${cartao()}".toByteArray(), null)
            try { Thread.sleep(if (n++ < 3) 1000 else 20000) } catch (e: InterruptedException) { return }
        }
    }

    // ── HTTP
    private class Pedido(val metodo: String, val caminho: String, val q: Map<String, String>, val cab: Map<String, String>, val entrada: InputStream)

    private fun linha(i: InputStream): String {
        val s = java.io.ByteArrayOutputStream()
        while (true) {
            val c = i.read()
            if (c < 0) throw IOException("fim")
            if (c == '\n'.code) break
            if (s.size() > 8192) throw Erro(431, "grande demais")
            s.write(c)
        }
        return s.toString("UTF-8").trimEnd('\r')
    }

    /** Atende um pedido; true = a conexão continua aberta para o próximo. */
    private fun atender(i: InputStream, o: OutputStream, ip: String): Boolean {
        var segue = false
        try {
            val p = linha(i).split(" ")
            if (p.size != 3) throw Erro(400, "pedido inválido")
            val cab = HashMap<String, String>()
            while (true) {
                val l = linha(i)
                if (l.isEmpty()) break
                if (cab.size > 60) throw Erro(431, "grande demais")
                val k = l.indexOf(':')
                if (k > 0) cab[l.substring(0, k).trim().lowercase()] = l.substring(k + 1).trim()
            }
            val q = HashMap<String, String>()
            p[1].substringAfter('?', "").split('&').filter { it.isNotEmpty() }.forEach {
                q[it.substringBefore('=')] = URLDecoder.decode(it.substringAfter('=', ""), "UTF-8")
            }
            val pedido = Pedido(p[0], p[1].substringBefore('?'), q, cab, i)
            if (p[0] == "GET" && pedido.caminho == "/mini" && cab["connection"]?.lowercase() == "keep-alive") {
                quem(pedido)
                val b = miniatura(pedido)
                o.write(("HTTP/1.1 200 x\r\nContent-Type: image/jpeg\r\nContent-Length: ${b.size}\r\nConnection: keep-alive\r\n\r\n").toByteArray() + b)
                segue = true
            } else responder(pedido, o, ip)
        } catch (e: Erro) {
            json(o, e.codigo, JSONObject().put("ok", false).put("motivo", e.message))
        } catch (e: IOException) {
            throw e
        } catch (e: Exception) {
            Log.w(ETIQUETA, "erro atendendo", e)
            json(o, 500, JSONObject().put("ok", false).put("motivo", "não deu certo"))
        }
        o.flush()
        return segue
    }

    private fun json(o: OutputStream, codigo: Int, d: JSONObject) {
        val b = d.toString().toByteArray()
        o.write("HTTP/1.1 $codigo x\r\nContent-Type: application/json; charset=utf-8\r\nContent-Length: ${b.size}\r\nConnection: close\r\n\r\n".toByteArray())
        o.write(b)
    }

    private fun corpo(p: Pedido): JSONObject {
        val n = p.cab["content-length"]?.toIntOrNull() ?: 0
        if (n < 0 || n > 256 * 1024) throw Erro(413, "grande demais")
        val b = ByteArray(n)
        var k = 0
        while (k < n) { val r = p.entrada.read(b, k, n - k); if (r < 0) throw IOException("fim"); k += r }
        return try { JSONObject(String(b, Charsets.UTF_8)) } catch (e: Exception) { throw Erro(400, "pedido inválido") }
    }

    private fun quem(p: Pedido, gravar: Boolean = false): Quem {
        val a = p.cab["authorization"] ?: ""
        val r = (if (a.startsWith("Bearer ")) estado.conferir(a.substring(7)) else null) ?: throw Erro(401, "precisa de permissão")
        if (gravar && !r.gravar) throw Erro(403, "este aparelho não aceita receber arquivos seus")
        return r
    }

    private fun responder(p: Pedido, o: OutputStream, ip: String) {
        when ("${p.metodo} ${p.caminho}") {
            "GET /info" -> json(o, 200, cartao())
            "POST /pedir" -> json(o, 200, pedir(corpo(p), ip))
            "GET /lista" -> {
                val q = quem(p)
                json(o, 200, JSONObject().put("itens", listar(p.q["c"] ?: "/")).put("gravar", q.gravar))
            }
            "GET /arq", "HEAD /arq" -> { quem(p); mandarArquivo(p, o) }
            "POST /pasta" -> {
                quem(p, true)
                val d = corpo(p)
                val f = synchronized(TRAVA) {
                    nomeLivre(destino(d.optString("c")), nomeSeguro(d.optString("n", "Pasta"))).also { if (!it.mkdir()) throw Erro(500, "não consegui criar a pasta") }
                }
                json(o, 200, JSONObject().put("ok", true).put("n", f.name))
            }
            "PUT /arq" -> receber(p, o)
            else -> throw Erro(404, "não encontrado")
        }
    }

    /** Prévia pequena em JPEG de foto, vídeo ou PDF, sem mandar o arquivo inteiro. */
    private fun miniatura(p: Pedido): ByteArray {
        val f = resolver(estado.pastas(), p.q["c"] ?: "") ?: throw Erro(404, "não encontrado")
        if (!f.isFile) throw Erro(404, "não encontrado")
        val lado = (p.q["l"]?.toIntOrNull() ?: 256).coerceIn(64, 512)
        val tipo = MimeTypeMap.getSingleton().getMimeTypeFromExtension(f.extension.lowercase()) ?: ""
        val b = try {
            when {
                tipo == "application/pdf" -> pagina(f, lado)
                !tipo.startsWith("image/") && !tipo.startsWith("video/") -> null
                Build.VERSION.SDK_INT >= 29 -> daGaleria(f, lado) ?: android.util.Size(lado, lado).let {
                    if (tipo.startsWith("image/")) ThumbnailUtils.createImageThumbnail(f, it, null) else ThumbnailUtils.createVideoThumbnail(f, it, null)
                }
                tipo.startsWith("image/") -> antiga(f, lado)
                else -> @Suppress("DEPRECATION") ThumbnailUtils.createVideoThumbnail(f.path, MediaStore.Video.Thumbnails.MINI_KIND)
            }
        } catch (e: IOException) { null } catch (e: RuntimeException) { null } catch (e: OutOfMemoryError) { null } ?: throw Erro(415, "sem prévia")
        val k = minOf(1f, lado.toFloat() / maxOf(b.width, b.height))
        val m = if (k < 1f) Bitmap.createScaledBitmap(b, maxOf(1, (b.width * k).toInt()), maxOf(1, (b.height * k).toInt()), true) else b
        return java.io.ByteArrayOutputStream().also { m.compress(Bitmap.CompressFormat.JPEG, 82, it) }.toByteArray()
    }

    /** A prévia que o Android já guarda para a Galeria: quase sempre pronta. */
    @androidx.annotation.RequiresApi(29)
    private fun daGaleria(f: File, lado: Int): Bitmap? = try {
        val base = MediaStore.Files.getContentUri("external")
        @Suppress("DEPRECATION")
        val id = ctx.contentResolver.query(base, arrayOf(MediaStore.MediaColumns._ID), MediaStore.MediaColumns.DATA + "=?", arrayOf(f.path), null)
            ?.use { if (it.moveToFirst()) it.getLong(0) else null }
        id?.let { ctx.contentResolver.loadThumbnail(android.content.ContentUris.withAppendedId(base, it), android.util.Size(lado, lado), null) }
    } catch (e: IOException) { null } catch (e: RuntimeException) { null }

    private fun antiga(f: File, lado: Int): Bitmap? {
        val op = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(f.path, op)
        op.inSampleSize = maxOf(1, Integer.highestOneBit(maxOf(1, maxOf(op.outWidth, op.outHeight) / lado)))
        op.inJustDecodeBounds = false
        val b = BitmapFactory.decodeFile(f.path, op) ?: return null
        val graus = when (ExifInterface(f.path).getAttributeInt(ExifInterface.TAG_ORIENTATION, 1)) { 3 -> 180f; 6 -> 90f; 8 -> 270f; else -> return b }
        return Bitmap.createBitmap(b, 0, 0, b.width, b.height, Matrix().apply { postRotate(graus) }, true)
    }

    private fun pagina(f: File, lado: Int): Bitmap =
        PdfRenderer(ParcelFileDescriptor.open(f, ParcelFileDescriptor.MODE_READ_ONLY)).use { r ->
            r.openPage(0).use { g ->
                val k = lado.toFloat() / maxOf(g.width, g.height)
                Bitmap.createBitmap(maxOf(1, (g.width * k).toInt()), maxOf(1, (g.height * k).toInt()), Bitmap.Config.ARGB_8888).also {
                    it.eraseColor(Color.WHITE)
                    g.render(it, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
                }
            }
        }

    private fun mandarArquivo(p: Pedido, o: OutputStream) {
        val f = resolver(estado.pastas(), p.q["c"] ?: "") ?: throw Erro(404, "não encontrado")
        if (!f.isFile) throw Erro(404, "não encontrado")
        RandomAccessFile(f, "r").use { a ->
            val tam = a.length()
            var ini = 0L
            var fim = tam
            val r = p.cab["range"]
            val parcial = r != null && r.startsWith("bytes=") && ',' !in r
            if (parcial) {
                val x = r!!.substring(6).substringBefore('-')
                val y = r.substring(6).substringAfter('-', "")
                if (x.isNotEmpty()) { ini = x.toLongOrNull() ?: 0; if (y.isNotEmpty()) fim = minOf((y.toLongOrNull() ?: tam) + 1, tam) }
                else ini = maxOf(0, tam - (y.toLongOrNull() ?: 0))
                if (ini >= tam || ini >= fim) throw Erro(416, "faixa inválida")
            }
            val tipo = MimeTypeMap.getSingleton().getMimeTypeFromExtension(f.extension.lowercase()) ?: "application/octet-stream"
            o.write(("HTTP/1.1 ${if (parcial) 206 else 200} x\r\nContent-Type: $tipo\r\nContent-Length: ${fim - ini}\r\nAccept-Ranges: bytes\r\n" +
                (if (parcial) "Content-Range: bytes $ini-${fim - 1}/$tam\r\n" else "") + "Connection: close\r\n\r\n").toByteArray())
            if (p.metodo == "HEAD") return
            a.seek(ini)
            val b = ByteArray(BLOCO)
            var resta = fim - ini
            while (resta > 0) {
                val n = a.read(b, 0, minOf(resta, b.size.toLong()).toInt())
                if (n < 0) throw IOException("o arquivo encolheu")
                o.write(b, 0, n)
                resta -= n
            }
        }
    }

    private fun receber(p: Pedido, o: OutputStream) {
        val de = quem(p, true)
        val tam = p.cab["content-length"]?.toLongOrNull()?.takeIf { it >= 0 } ?: throw Erro(411, "faltou o tamanho")
        val dir = destino(p.q["c"] ?: "")
        if (dir.usableSpace < tam + (64L shl 20)) throw Erro(507, "não há espaço no outro aparelho")
        val parte = File(dir, ".${hex(aleatorio(8))}.simba-parte")
        val f: File
        try {
            parte.outputStream().use { s ->
                val b = ByteArray(BLOCO)
                var resta = tam
                while (resta > 0) {
                    val n = p.entrada.read(b, 0, minOf(resta, b.size.toLong()).toInt())
                    if (n < 0) throw IOException("a conexão caiu no meio")
                    s.write(b, 0, n)
                    resta -= n
                }
            }
            f = synchronized(TRAVA) {
                nomeLivre(dir, nomeSeguro(p.q["n"] ?: "arquivo")).also { if (!parte.renameTo(it)) throw Erro(500, "não consegui salvar") }
            }
        } finally {
            parte.delete()
        }
        json(o, 200, JSONObject().put("ok", true).put("n", f.name))
        MediaScannerConnection.scanFile(ctx, arrayOf(f.path), null, null)      // aparece na Galeria
        if ((p.q["resta"] ?: "0") == "0") avisar(de.nome, f)
    }

    private fun pedir(d: JSONObject, ip: String): JSONObject {
        synchronized(castigo) { if ((castigo[ip] ?: 0) > System.currentTimeMillis()) throw Erro(429, "o pedido foi recusado há pouco; tente de novo em alguns segundos") }
        if (!umPedido.tryAcquire()) throw Erro(429, "há outro pedido esperando resposta")
        val r: PedidoArquivos.Resposta
        val nome = limpo(d.optString("nome"), 40).ifEmpty { "Alguém" }
        val so = limpo(d.optString("so"), 10)
        try {
            r = PedidoArquivos.perguntar(ctx, PedidoArquivos.Info(nome, so, limpo(d.optString("ap"), 40), d.optString("foto"), estado.pastas().keys.toList()))
        } finally {
            umPedido.release()
        }
        if (!r.aceito) {
            synchronized(castigo) { castigo[ip] = System.currentTimeMillis() + 20000 }
            return JSONObject().put("ok", false).put("motivo", if (r.respondeu) "recusado" else "ninguém respondeu")
        }
        val ficha = Base64.encodeToString(aleatorio(32), Base64.URL_SAFE or Base64.NO_WRAP or Base64.NO_PADDING)
        estado.liberar(ficha, nome, so, r.gravar, r.sempre)
        return JSONObject().put("ok", true).put("ficha", ficha).put("gravar", r.gravar).put("sempre", r.sempre)
    }

    // ── arquivos daqui
    private fun listar(c: String): JSONArray {
        val pastas = estado.pastas()
        val real = resolver(pastas, c)
        val saida = JSONArray()
        if (real == null) {
            pastas.forEach { (n, f) -> saida.put(item(n, true, 0, f.lastModified())) }
            return saida
        }
        if (!real.isDirectory) throw Erro(if (real.exists()) 400 else 404, "não encontrado")
        val nomes = (real.list() ?: throw Erro(403, "o celular ainda não deu acesso aos arquivos")).filter { !it.startsWith(".") }
        // cada consulta ao armazenamento é lenta: uma só por arquivo (File faria três) e várias ao mesmo tempo
        val feitos = arrayOfNulls<Item>(nomes.size)
        val proximo = AtomicInteger(0)
        val ler = Runnable {
            while (true) {
                val n = proximo.getAndIncrement()
                if (n >= nomes.size) break
                val s = try { Os.stat("${real.path}/${nomes[n]}") } catch (e: ErrnoException) { continue }
                val d = OsConstants.S_ISDIR(s.st_mode)
                feitos[n] = Item(nomes[n], d, if (d) 0 else s.st_size, s.st_mtime)
            }
        }
        val outros = List(minOf(5, nomes.size / 100)) { fios.submit(ler) }
        ler.run()
        outros.forEach { it.get() }
        feitos.filterNotNull().map { it to it.nome.lowercase() }.sortedWith(compareBy({ !it.first.pasta }, { it.second }))
            .forEach { (i, _) -> saida.put(item(i.nome, i.pasta, i.tam, i.quando * 1000)) }
        return saida
    }

    private fun item(n: String, d: Boolean, t: Long, m: Long) = JSONObject().put("n", n).put("d", d).put("t", t).put("m", m / 1000)

    private fun resolver(pastas: Map<String, File>, c: String): File? {
        val partes = c.split('/').filter { it.isNotEmpty() }
        if (partes.isEmpty()) return null
        if (partes.any { it.startsWith(".") || '\\' in it || '\u0000' in it }) throw Erro(404, "não encontrado")
        val raiz = (pastas[partes[0]] ?: throw Erro(404, "não encontrado")).canonicalFile
        val real = File(raiz, partes.drop(1).joinToString("/")).canonicalFile
        if (real != raiz && !real.path.startsWith(raiz.path + "/")) throw Erro(404, "não encontrado")
        return real
    }

    private fun destino(c: String): File {
        val partes = c.trim('/').ifEmpty { "~" }
        var pastas = estado.pastas()
        if (partes.substringBefore('/') == "~") {
            val d = File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS), "Simba Remoto")
            d.mkdirs()
            pastas = mapOf("~" to d)
        }
        val f = resolver(pastas, partes)
        if (f == null || !f.isDirectory) throw Erro(404, "a pasta não existe mais")
        return f
    }

    private fun nomeLivre(d: File, nome: String): File {
        var f = File(d, nome)
        val ponto = nome.lastIndexOf('.').takeIf { it > 0 } ?: nome.length
        var n = 2
        while (f.exists()) f = File(d, "${nome.substring(0, ponto)} (${n++})${nome.substring(ponto)}")
        return f
    }

    private fun nomeSeguro(n: String) = n.replace('\\', '/').substringAfterLast('/').replace(Regex("[\\x00-\\x1f<>:\"/\\\\|?*]"), "_")
        .trim(' ', '.').take(180).ifEmpty { "arquivo" }

    private fun limpo(s: String, n: Int) = s.filter { !it.isISOControl() }.take(n)

    /** O que fica guardado: pastas que os outros veem e quem entra sem perguntar (só o hash da ficha). */
    class Estado(ctx: Context) {
        private val p = ctx.getSharedPreferences("arquivos_rede", Context.MODE_PRIVATE)

        var ligado: Boolean
            get() = p.getBoolean("ligado", false)
            set(v) = p.edit().putBoolean("ligado", v).apply()

        var escolhidas: Set<String>
            get() = p.getStringSet("pastas", null) ?: PADRAO
            set(v) = p.edit().putStringSet("pastas", v).apply()

        fun pastas(): Map<String, File> = todas().filter { it.key in escolhidas && it.value.isDirectory }

        fun liberados(): JSONObject = JSONObject(p.getString("liberados", "{}")!!)

        fun liberar(ficha: String, nome: String, so: String, gravar: Boolean, sempre: Boolean) = synchronized(TRAVA) {
            val d = JSONObject().put("nome", nome).put("so", so).put("gravar", gravar).put("desde", System.currentTimeMillis() / 1000)
            if (sempre) p.edit().putString("liberados", liberados().put(resumo(ficha), d).toString()).commit()
            else curtas[resumo(ficha)] = Pair(System.currentTimeMillis() + 12 * 3600_000L, d)
        }

        fun tirar(h: String) = synchronized(TRAVA) {
            val l = liberados()
            l.remove(h)
            p.edit().putString("liberados", l.toString()).commit()
        }

        fun conferir(ficha: String): Quem? = synchronized(TRAVA) {
            val h = resumo(ficha)
            val d = curtas[h]?.takeIf { it.first > System.currentTimeMillis() }?.second ?: liberados().optJSONObject(h) ?: return null
            Quem(d.optString("nome"), d.optBoolean("gravar"))
        }
    }

    companion object {
        const val PORTA = 21120
        private const val ETIQUETA = "SimbaArquivos"
        private const val BLOCO = 256 * 1024
        private const val APELIDO = "simba-arquivos"
        private val TRAVA = Any()
        private val curtas = HashMap<String, Pair<Long, JSONObject>>()
        val PADRAO = setOf("Câmera", "Documentos", "Download")

        @Suppress("DEPRECATION")
        fun todas(): Map<String, File> {
            fun d(t: String) = Environment.getExternalStoragePublicDirectory(t)
            return linkedMapOf("Câmera" to File(d(Environment.DIRECTORY_DCIM), "Camera"), "Documentos" to d(Environment.DIRECTORY_DOCUMENTS),
                "Download" to d(Environment.DIRECTORY_DOWNLOADS), "Imagens" to d(Environment.DIRECTORY_PICTURES),
                "Músicas" to d(Environment.DIRECTORY_MUSIC), "Vídeos" to d(Environment.DIRECTORY_MOVIES),
                "Armazenamento interno" to Environment.getExternalStorageDirectory())
        }

        fun nomeAparelho(): String {
            val fab = Build.MANUFACTURER.replaceFirstChar { it.uppercase() }
            return (if (Build.MODEL.startsWith(fab, ignoreCase = true)) Build.MODEL else "$fab ${Build.MODEL}").take(40)
        }

        private fun aleatorio(n: Int) = ByteArray(n).also { SecureRandom().nextBytes(it) }
        private fun hex(b: ByteArray) = b.joinToString("") { "%02x".format(it) }
        private fun resumo(s: String) = hex(MessageDigest.getInstance("SHA-256").digest(s.toByteArray()))

        /** A chave nunca sai do cofre do Android; o certificado dela é a identidade do aparelho. */
        @Synchronized
        private fun cofre(): KeyStore {
            val ks = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
            if (!ks.containsAlias(APELIDO)) {
                KeyPairGenerator.getInstance(KeyProperties.KEY_ALGORITHM_EC, "AndroidKeyStore").apply {
                    initialize(KeyGenParameterSpec.Builder(APELIDO, KeyProperties.PURPOSE_SIGN or KeyProperties.PURPOSE_VERIFY)
                        .setAlgorithmParameterSpec(java.security.spec.ECGenParameterSpec("secp256r1"))
                        .setDigests(KeyProperties.DIGEST_NONE, KeyProperties.DIGEST_SHA256, KeyProperties.DIGEST_SHA384, KeyProperties.DIGEST_SHA512)
                        .build())
                }.generateKeyPair()
            }
            return ks
        }

        private var meuId: String? = null
        fun id(): String = meuId ?: hex(MessageDigest.getInstance("SHA-256").digest(cofre().getCertificate(APELIDO).encoded)).also { meuId = it }
    }
}
