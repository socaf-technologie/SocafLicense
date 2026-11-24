package com.socaf.socaf_license

import android.os.Bundle
import android.view.WindowManager
import io.flutter.embedding.android.FlutterFragmentActivity

class MainActivity : FlutterFragmentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // no screenshots or screen recording: the screens show licence keys
        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
    }
}
