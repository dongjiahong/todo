package com.lele.navigator.data

import android.content.Context
import android.content.pm.PackageManager
import android.os.Build

/**
 * Android 17 (API 37) blocks local-network traffic for apps that do not hold
 * ACCESS_LOCAL_NETWORK. The permission is newer than our compile SDK, so it is
 * referenced by its platform string instead of Manifest.permission.
 */
object LocalNetworkPermission {
    const val PERMISSION = "android.permission.ACCESS_LOCAL_NETWORK"
    const val MIN_API = 37

    fun isRequired(): Boolean = Build.VERSION.SDK_INT >= MIN_API

    fun isGranted(context: Context): Boolean =
        !isRequired() || context.checkSelfPermission(PERMISSION) == PackageManager.PERMISSION_GRANTED
}
