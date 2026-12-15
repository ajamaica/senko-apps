package com.usesenko.app.ui.browser

import android.annotation.SuppressLint
import android.view.MotionEvent
import android.view.ViewGroup
import android.webkit.WebView
import android.widget.FrameLayout
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.ui.Modifier
import androidx.compose.ui.viewinterop.AndroidView

/** The holder owns the WebView; the Compose host only attaches it and observes touches. */
@SuppressLint("ClickableViewAccessibility")
@Composable
fun BrowserWebView(webView: WebView, modifier: Modifier = Modifier, onTouchDown: (() -> Unit)? = null) {
    val touchDown by rememberUpdatedState(onTouchDown)
    AndroidView(
        modifier = modifier,
        factory = { context -> FrameLayout(context) },
        update = { host ->
            if (webView.parent !== host) {
                releaseChildren(host)
                (webView.parent as? ViewGroup)?.removeView(webView)
                host.addView(webView, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT))
            }
            webView.setOnTouchListener { view, event ->
                val action = event.actionMasked
                if (action == MotionEvent.ACTION_DOWN) touchDown?.invoke()
                when (action) {
                    MotionEvent.ACTION_DOWN, MotionEvent.ACTION_MOVE, MotionEvent.ACTION_POINTER_DOWN ->
                        view.parent?.requestDisallowInterceptTouchEvent(true)
                    MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL ->
                        view.parent?.requestDisallowInterceptTouchEvent(false)
                }
                false
            }
        },
        onRelease = ::releaseChildren,
    )
}

private fun releaseChildren(host: FrameLayout) {
    host.requestDisallowInterceptTouchEvent(false)
    for (index in 0 until host.childCount) host.getChildAt(index).setOnTouchListener(null)
    host.removeAllViews()
}
