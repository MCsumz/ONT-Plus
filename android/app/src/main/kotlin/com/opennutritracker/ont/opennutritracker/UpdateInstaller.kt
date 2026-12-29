package com.opennutritracker.ont.opennutritracker

import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import androidx.core.content.FileProvider
import java.io.File

/**
 * Its own class, so the manifest entry cannot clash with a plugin's
 * FileProvider.
 */
class UpdateFileProvider : FileProvider()

/**
 * Hands a downloaded ONT+ APK to the system's package installer, which asks
 * the user before anything happens and refuses one signed with another key.
 * It also leads to the "install unknown apps" switch when that is still off.
 */
object UpdateInstaller {
    fun install(context: Context, path: String): Boolean {
        val file = File(path)
        // Downloaded updates only, whatever path is asked for.
        require(file.canonicalFile.parentFile == File(context.cacheDir, "updates").canonicalFile)
        val uri = FileProvider.getUriForFile(
            context,
            "${context.packageName}.updates",
            file,
        )
        val intent = Intent(Intent.ACTION_VIEW)
            .setDataAndType(uri, "application/vnd.android.package-archive")
            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        return try {
            context.startActivity(intent)
            true
        } catch (e: ActivityNotFoundException) {
            false
        }
    }
}
