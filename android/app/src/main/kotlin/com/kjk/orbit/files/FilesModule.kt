package com.kjk.orbit.files

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.provider.DocumentsContract
import androidx.documentfile.provider.DocumentFile
import com.kjk.orbit.bridge.NativeResult
import org.json.JSONArray
import org.json.JSONObject

/**
 * File access through the Storage Access Framework: Orbive can only touch the
 * single folder the user picked (and everything inside it). Paths are relative
 * to that folder; ".." is rejected.
 */
class FilesModule(private val context: Context) {
    private val prefs = context.getSharedPreferences("files", Context.MODE_PRIVATE)

    fun saveRoot(uri: Uri) {
        runCatching {
            context.contentResolver.takePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
        }
        prefs.edit().putString("root", uri.toString()).apply()
    }

    fun forget(): NativeResult {
        prefs.getString("root", null)?.let { u ->
            runCatching { context.contentResolver.releasePersistableUriPermission(Uri.parse(u), Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION) }
        }
        prefs.edit().remove("root").apply()
        return NativeResult(ok = true, data = emptyMap())
    }

    private fun root(): DocumentFile? = prefs.getString("root", null)?.let { DocumentFile.fromTreeUri(context, Uri.parse(it)) }?.takeIf { it.exists() }

    private fun noRoot() = NativeResult(ok = false, errorCode = "no_folder", message = "Pick a folder for Orbive first (Settings > Files).", data = emptyMap())
    private fun err(code: String, msg: String) = NativeResult(ok = false, errorCode = code, message = msg, data = emptyMap())

    fun status(): NativeResult {
        val r = root()
        return NativeResult(ok = true, data = mapOf("granted" to (r != null).toString(), "name" to (r?.name ?: "")))
    }

    private fun segments(path: String): List<String>? {
        val parts = path.split('/').filter { it.isNotBlank() && it != "." }
        return if (parts.any { it == ".." }) null else parts
    }

    private fun resolve(path: String): DocumentFile? {
        var cur = root() ?: return null
        for (s in segments(path) ?: return null) cur = cur.findFile(s) ?: return null
        return cur
    }

    private fun entry(f: DocumentFile, parent: String) = JSONObject()
        .put("name", f.name ?: "").put("dir", f.isDirectory).put("size", f.length()).put("modified", f.lastModified())
        .put("path", if (parent.isBlank()) (f.name ?: "") else "$parent/${f.name}")

    fun list(path: String, limit: Int): NativeResult {
        root() ?: return noRoot()
        val dir = resolve(path) ?: return err("not_found", "Folder not found.")
        if (!dir.isDirectory) return err("not_a_folder", "That is a file, not a folder.")
        val arr = JSONArray()
        dir.listFiles().sortedWith(compareBy({ !it.isDirectory }, { it.name?.lowercase() })).take(limit).forEach { arr.put(entry(it, path.trim('/'))) }
        return NativeResult(ok = true, data = mapOf("count" to arr.length().toString(), "items" to arr.toString()))
    }

    fun search(query: String, limit: Int): NativeResult {
        val r = root() ?: return noRoot()
        val out = JSONArray()
        var visited = 0
        val queue = ArrayDeque<Pair<DocumentFile, String>>()
        queue.add(r to "")
        while (queue.isNotEmpty() && out.length() < limit && visited < 3000) {
            val (dir, p) = queue.removeFirst()
            for (f in dir.listFiles()) {
                visited++
                val np = if (p.isBlank()) (f.name ?: "") else "$p/${f.name}"
                if (f.name?.contains(query, true) == true) out.put(entry(f, p))
                if (f.isDirectory) queue.add(f to np)
                if (out.length() >= limit) break
            }
        }
        return NativeResult(ok = true, data = mapOf("count" to out.length().toString(), "items" to out.toString(), "scanned" to visited.toString()))
    }

    fun readText(path: String, maxChars: Int): NativeResult {
        root() ?: return noRoot()
        val f = resolve(path) ?: return err("not_found", "File not found.")
        if (f.isDirectory) return err("not_a_file", "That is a folder.")
        val ext = (f.name ?: "").substringAfterLast('.', "").lowercase()
        val textual = f.type?.startsWith("text/") == true || ext in setOf("txt", "md", "csv", "json", "xml", "html", "log", "yaml", "yml", "ini")
        if (!textual) return err("unsupported_type", "Only plain-text files can be read (PDF/Office files are not supported yet).")
        val text = context.contentResolver.openInputStream(f.uri)?.bufferedReader()?.use { r ->
            val buf = CharArray(maxChars + 1); val n = r.read(buf); if (n <= 0) "" else String(buf, 0, minOf(n, maxChars))
        } ?: return err("read_failed", "Could not read the file.")
        return NativeResult(ok = true, data = mapOf("name" to (f.name ?: ""), "text" to text, "truncated" to (text.length >= maxChars).toString()))
    }

    fun createFolder(parent: String, name: String): NativeResult {
        root() ?: return noRoot()
        if ('/' in name || name == ".." ) return err("invalid_name", "Invalid folder name.")
        val p = resolve(parent) ?: return err("not_found", "Parent folder not found.")
        if (p.findFile(name) != null) return err("exists", "Something with that name already exists.")
        val d = p.createDirectory(name) ?: return err("create_failed", "Could not create the folder.")
        return NativeResult(ok = true, data = mapOf("path" to (if (parent.isBlank()) name else "${parent.trim('/')}/$name"), "name" to (d.name ?: name)))
    }

    fun createFile(parent: String, name: String, content: String): NativeResult {
        root() ?: return noRoot()
        if ('/' in name || name == "..") return err("invalid_name", "Invalid file name.")
        val p = resolve(parent) ?: return err("not_found", "Parent folder not found.")
        if (p.findFile(name) != null) return err("exists", "A file with that name already exists.")
        val f = p.createFile("text/plain", name.removeSuffix(".txt")) ?: return err("create_failed", "Could not create the file.")
        context.contentResolver.openOutputStream(f.uri)?.bufferedWriter()?.use { it.write(content) }
        return NativeResult(ok = true, data = mapOf("name" to (f.name ?: name)))
    }

    fun rename(path: String, newName: String): NativeResult {
        root() ?: return noRoot()
        if ('/' in newName || newName == "..") return err("invalid_name", "Invalid name.")
        val f = resolve(path) ?: return err("not_found", "Not found.")
        return if (f.renameTo(newName)) NativeResult(ok = true, data = mapOf("name" to newName)) else err("rename_failed", "Could not rename.")
    }

    fun delete(path: String): NativeResult {
        root() ?: return noRoot()
        if (segments(path).isNullOrEmpty()) return err("invalid_path", "Refusing to delete the whole shared folder.")
        val f = resolve(path) ?: return err("not_found", "Not found.")
        return if (f.delete()) NativeResult(ok = true, data = emptyMap()) else err("delete_failed", "Could not delete.")
    }

    fun move(path: String, destFolder: String): NativeResult {
        root() ?: return noRoot()
        val segs = segments(path)
        if (segs.isNullOrEmpty()) return err("invalid_path", "Invalid path.")
        val src = resolve(path) ?: return err("not_found", "Not found.")
        val srcParent = resolve(segs.dropLast(1).joinToString("/")) ?: return err("not_found", "Source folder not found.")
        val dst = resolve(destFolder) ?: return err("not_found", "Destination folder not found.")
        if (!dst.isDirectory) return err("not_a_folder", "Destination is not a folder.")
        if (dst.findFile(src.name ?: "") != null) return err("exists", "The destination already has an item with that name.")
        return try {
            val moved = DocumentsContract.moveDocument(context.contentResolver, src.uri, srcParent.uri, dst.uri)
            if (moved != null) NativeResult(ok = true, data = emptyMap()) else err("move_failed", "This storage provider cannot move that item.")
        } catch (e: Exception) {
            err("move_failed", "Could not move: ${e.javaClass.simpleName}")
        }
    }

    fun open(path: String, share: Boolean): NativeResult {
        root() ?: return noRoot()
        val f = resolve(path) ?: return err("not_found", "Not found.")
        if (f.isDirectory) return err("not_a_file", "That is a folder.")
        val i = if (share) Intent.createChooser(Intent(Intent.ACTION_SEND).setType(f.type ?: "*/*").putExtra(Intent.EXTRA_STREAM, f.uri).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION), "Share")
        else Intent(Intent.ACTION_VIEW).setDataAndType(f.uri, f.type ?: "*/*").addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        return try {
            context.startActivity(i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)); NativeResult(ok = true, data = emptyMap())
        } catch (e: Exception) {
            err("no_handler", "No app can open this file.")
        }
    }
}
