package com.usesenko.app.ui.chat.maps

import com.usesenko.app.ui.components.SenkoCircleButton
import android.Manifest
import android.annotation.SuppressLint
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.location.Location
import android.location.LocationManager
import android.net.Uri
import android.os.Build
import android.os.CancellationSignal
import androidx.annotation.RequiresApi
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.FormatListBulleted
import androidx.compose.material.icons.automirrored.filled.OpenInNew
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.Map
import androidx.compose.material.icons.filled.MyLocation
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import com.usesenko.app.ui.chat.blocks.RichCard
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoActionSize
import com.usesenko.app.ui.components.SenkoCloseButton
import com.usesenko.app.ui.components.SenkoDialog
import com.usesenko.app.ui.components.SenkoDialogAction
import com.usesenko.app.ui.components.SenkoSegmented
import com.usesenko.app.ui.theme.SenkoRadius
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.chat.blocks.RichFullScreenDialog
import androidx.core.content.ContextCompat
import androidx.core.graphics.drawable.toBitmap
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.usesenko.app.R
import com.usesenko.app.maps.LatLon
import com.usesenko.app.maps.MapBlock
import com.usesenko.app.maps.MapLinks
import com.usesenko.app.maps.Polyline6
import com.usesenko.app.maps.RouteFile
import com.usesenko.app.maps.RouteFiles
import com.usesenko.app.ui.theme.ChatColors
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withTimeoutOrNull
import kotlin.coroutines.resume
import kotlinx.coroutines.withContext
import org.maplibre.android.MapLibre
import org.maplibre.android.camera.CameraUpdateFactory
import org.maplibre.android.geometry.LatLng
import org.maplibre.android.geometry.LatLngBounds
import org.maplibre.android.maps.MapLibreMap
import org.maplibre.android.maps.MapLibreMapOptions
import org.maplibre.android.maps.MapView
import org.maplibre.android.maps.Style
import org.maplibre.android.style.expressions.Expression
import org.maplibre.android.style.layers.CircleLayer
import org.maplibre.android.style.layers.LineLayer
import org.maplibre.android.style.layers.PropertyFactory.circleColor
import org.maplibre.android.style.layers.PropertyFactory.circleRadius
import org.maplibre.android.style.layers.PropertyFactory.circleStrokeColor
import org.maplibre.android.style.layers.PropertyFactory.circleStrokeWidth
import org.maplibre.android.style.layers.PropertyFactory.iconAllowOverlap
import org.maplibre.android.style.layers.PropertyFactory.iconAnchor
import org.maplibre.android.style.layers.PropertyFactory.iconImage
import org.maplibre.android.style.layers.PropertyFactory.lineCap
import org.maplibre.android.style.layers.PropertyFactory.lineColor
import org.maplibre.android.style.layers.PropertyFactory.lineJoin
import org.maplibre.android.style.layers.PropertyFactory.lineWidth
import org.maplibre.android.style.layers.PropertyFactory.textAnchor
import org.maplibre.android.style.layers.PropertyFactory.textColor
import org.maplibre.android.style.layers.PropertyFactory.textField
import org.maplibre.android.style.layers.PropertyFactory.textFont
import org.maplibre.android.style.layers.PropertyFactory.textHaloColor
import org.maplibre.android.style.layers.PropertyFactory.textHaloWidth
import org.maplibre.android.style.layers.PropertyFactory.textOffset
import org.maplibre.android.style.layers.PropertyFactory.textOptional
import org.maplibre.android.style.layers.PropertyFactory.textSize
import org.maplibre.android.style.layers.SymbolLayer
import org.maplibre.android.style.sources.GeoJsonSource
import org.maplibre.geojson.Feature
import org.maplibre.geojson.FeatureCollection
import org.maplibre.geojson.LineString
import org.maplibre.geojson.Point

// The only URLs the map loads are these fixed OpenFreeMap styles (and the tiles they reference).
private const val LIGHT_STYLE = "https://tiles.openfreemap.org/styles/liberty"
private const val DARK_STYLE = "https://tiles.openfreemap.org/styles/dark"
private const val ATTRIBUTION = "© OpenStreetMap · OpenFreeMap"

private const val SRC_ROUTES = "chat-map-routes"
private const val SRC_PINS = "chat-map-pins"
private const val MARKER = "chat-map-marker"
private const val SRC_ME = "chat-map-me"
// A font both OpenFreeMap styles serve; the MapLibre default stack 404s there and drops the pin layer.
private const val PIN_FONT = "Noto Sans Regular"
// Room around fitted content for the pin icon and its label.
private const val FIT_PADDING_DP = 40
private const val STYLE_TIMEOUT_MS = 10_000L
private const val FRESH_FIX_TIMEOUT_MS = 9_000L
private const val RECENTER_MIN_ZOOM = 15.0

private class LoadedRoute(val file: RouteFile, val points: List<LatLon>)

/**
 * Renders a ```map block as a static map card; tap opens an interactive full-screen dialog.
 * Returns false (rendering nothing) when [code] is not a valid block, e.g. while it is still
 * streaming, so the caller falls back to the plain code block.
 */
@Composable
fun ChatMapCard(code: String, modifier: Modifier = Modifier): Boolean {
    val block = remember(code) { MapBlock.parse(code) } ?: return false
    // null = still loading. Route files are read off the main thread.
    var routes by remember(code) { mutableStateOf<List<LoadedRoute>?>(null) }
    var selected by remember(code) { mutableIntStateOf(0) }
    var fullScreen by remember { mutableStateOf(false) }
    val context = LocalContext.current
    LaunchedEffect(code) {
        routes = withContext(Dispatchers.IO) {
            val dir = RouteFiles.hostDir(context)
            block.routes.mapNotNull { ref ->
                RouteFiles.read(dir, ref)?.let { LoadedRoute(it, Polyline6.decode(it.polyline)) }
            }
        }
    }
    val openLabel = stringResource(R.string.chat_map_open)
    val loaded = routes
    val summary = loaded?.getOrNull(selected)?.file?.let(MapLinks::summary)
        ?: if (loaded != null && loaded.size < block.routes.size) stringResource(R.string.chat_map_route_unavailable) else ""

    RichCard(
        openLabel = openLabel,
        bodyHeight = 220.dp,
        onOpen = { fullScreen = true },
        modifier = modifier,
        footer = {
            Text(summary, style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant,
                maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
            Text(ATTRIBUTION, style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1)
        },
    ) {
        ChatMapView(block, loaded.orEmpty(), selected, interactive = false, Modifier.matchParentSize())
    }
    // State lives in this (card) composition, which stays alive while the dialog is up.
    if (fullScreen) {
        ChatMapFullScreen(block, loaded.orEmpty(), selected, onSelect = { selected = it }, onDismiss = { fullScreen = false })
    }
    return true
}

@Composable
private fun ChatMapView(
    block: MapBlock, routes: List<LoadedRoute>, selected: Int, interactive: Boolean, modifier: Modifier,
    /** Device location to draw as a dot (full screen only; null = none). */
    me: LatLon? = null,
    onMapReady: (MapLibreMap) -> Unit = {},
) {
    val context = LocalContext.current
    val dark = ChatColors.isDark
    var failed by remember { mutableStateOf(false) }
    var map by remember { mutableStateOf<MapLibreMap?>(null) }
    var style by remember { mutableStateOf<Style?>(null) }
    val mapView = remember {
        MapLibre.getInstance(context)
        // TextureView mode: clips to the card's rounded corners and composes correctly inside
        // a scrolling list and a dialog (a SurfaceView punches through both).
        MapView(context, MapLibreMapOptions.createFromAttributes(context).textureMode(true)).apply {
            onCreate(null)
            addOnDidFailLoadingMapListener { failed = true }
            getMapAsync { m ->
                m.uiSettings.setAllGesturesEnabled(interactive)
                m.uiSettings.isCompassEnabled = interactive
                // Attribution is shown as text; the built-in button would open third-party links.
                m.uiSettings.isAttributionEnabled = false
                m.uiSettings.isLogoEnabled = false
                map = m
            }
        }
    }

    // Forward the host lifecycle; tear the GL surface down when the card leaves composition.
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    DisposableEffect(lifecycle, mapView) {
        var started = false
        var resumed = false
        val observer = LifecycleEventObserver { _, event ->
            when (event) {
                Lifecycle.Event.ON_START -> if (!started) { mapView.onStart(); started = true }
                Lifecycle.Event.ON_RESUME -> if (!resumed) { mapView.onResume(); resumed = true }
                Lifecycle.Event.ON_PAUSE -> if (resumed) { mapView.onPause(); resumed = false }
                Lifecycle.Event.ON_STOP -> if (started) { mapView.onStop(); started = false }
                else -> Unit
            }
        }
        lifecycle.addObserver(observer)
        onDispose {
            lifecycle.removeObserver(observer)
            if (resumed) mapView.onPause()
            if (started) mapView.onStop()
            mapView.onDestroy()
        }
    }

    // (Re)load the base style when the map is ready or the theme flips; add empty sources/layers.
    LaunchedEffect(map, dark) {
        val m = map ?: return@LaunchedEffect
        style = null
        failed = false
        m.setStyle(Style.Builder().fromUri(if (dark) DARK_STYLE else LIGHT_STYLE)) { s ->
            ContextCompat.getDrawable(context, R.drawable.ic_map_pin)?.let { s.addImage(MARKER, it.toBitmap(72, 72)) }
            s.addSource(GeoJsonSource(SRC_ROUTES, FeatureCollection.fromFeatures(emptyList())))
            s.addSource(GeoJsonSource(SRC_PINS, FeatureCollection.fromFeatures(emptyList())))
            s.addLayer(LineLayer("chat-map-routes-alt", SRC_ROUTES)
                // style: exception (Document and canvas content: the other routes' line drawn on the map)
                .withProperties(lineColor("#9AA0A6"), lineWidth(4f), lineCap("round"), lineJoin("round"))
                .withFilter(Expression.eq(Expression.get("selected"), false)))
            s.addLayer(LineLayer("chat-map-routes-main", SRC_ROUTES)
                // style: exception (Document and canvas content: the chosen route's line drawn on the map)
                .withProperties(lineColor("#1A73E8"), lineWidth(5f), lineCap("round"), lineJoin("round"))
                .withFilter(Expression.eq(Expression.get("selected"), true)))
            s.addSource(GeoJsonSource(SRC_ME, FeatureCollection.fromFeatures(emptyList())))
            s.addLayer(CircleLayer("chat-map-me", SRC_ME).withProperties(
                // style: exception (Document and canvas content: the device's location dot drawn on the map)
                circleRadius(7f), circleColor("#1A73E8"), circleStrokeColor("#FFFFFF"), circleStrokeWidth(2.5f)))
            s.addLayer(SymbolLayer("chat-map-pins", SRC_PINS).withProperties(
                iconImage(MARKER), iconAnchor("bottom"), iconAllowOverlap(true),
                textField(Expression.get("title")), textFont(arrayOf(PIN_FONT)), textAnchor("top"), textOffset(arrayOf(0f, 0.3f)), textSize(12f),
                textColor(if (dark) "#FFFFFF" else "#202124"), textHaloColor(if (dark) "#000000" else "#FFFFFF"),
                textHaloWidth(1.5f), textOptional(true)))
            failed = false
            style = s
        }
        // Offline, MapLibre parks requests until connectivity returns instead of reporting a
        // failure, so also treat a style that has not loaded in time as unavailable.
        delay(STYLE_TIMEOUT_MS)
        if (style == null) failed = true
    }

    LaunchedEffect(map) { map?.let(onMapReady) }

    // The device-location dot, when the full-screen view has one.
    LaunchedEffect(style, me) {
        val s = style ?: return@LaunchedEffect
        val features = me?.let { listOf(Feature.fromGeometry(Point.fromLngLat(it.lon, it.lat))) }.orEmpty()
        s.getSourceAs<GeoJsonSource>(SRC_ME)?.setGeoJson(FeatureCollection.fromFeatures(features))
    }

    // Push route/pin data whenever the style, routes or selection change.
    LaunchedEffect(style, routes, selected) {
        val s = style ?: return@LaunchedEffect
        // A line needs 2+ points; the decoder has already dropped out-of-range ones.
        val lines = routes.mapIndexedNotNull { i, r ->
            if (r.points.size < 2) return@mapIndexedNotNull null
            Feature.fromGeometry(LineString.fromLngLats(r.points.map { Point.fromLngLat(it.lon, it.lat) }))
                .apply { addBooleanProperty("selected", i == selected) }
        }
        val pins = block.pins.map { p ->
            Feature.fromGeometry(Point.fromLngLat(p.lon, p.lat)).apply { addStringProperty("title", p.title) }
        }
        s.getSourceAs<GeoJsonSource>(SRC_ROUTES)?.setGeoJson(FeatureCollection.fromFeatures(lines))
        s.getSourceAs<GeoJsonSource>(SRC_PINS)?.setGeoJson(FeatureCollection.fromFeatures(pins))
    }

    // Frame the content once per style load / route set (not on selection, so user panning sticks).
    LaunchedEffect(style, routes) {
        val m = map ?: return@LaunchedEffect
        if (style == null) return@LaunchedEffect
        // LatLng() throws outside lat [-90, 90]; route points and pins are validated upstream, but
        // filter again so a bad file can never crash the chat every time it opens.
        val all = (routes.flatMap { it.points } + block.pins.map { LatLon(it.lat, it.lon) })
            .filter { it.lat in -90.0..90.0 && it.lon in -180.0..180.0 }
        val cam = block.camera
        when {
            cam != null -> m.moveCamera(CameraUpdateFactory.newLatLngZoom(LatLng(cam.lat, cam.lon), MapLinks.zoomForSpan(cam.spanM)))
            all.distinct().size >= 2 -> runCatching {
                LatLngBounds.Builder().includes(all.map { LatLng(it.lat, it.lon) }).build()
            }.getOrNull()?.let { bounds ->
                m.moveCamera(CameraUpdateFactory.newLatLngBounds(bounds, (FIT_PADDING_DP * context.resources.displayMetrics.density).toInt()))
            }
            all.isNotEmpty() -> m.moveCamera(CameraUpdateFactory.newLatLngZoom(LatLng(all[0].lat, all[0].lon), 15.0))
        }
    }

    Box(modifier) {
        AndroidView(factory = { mapView }, modifier = Modifier.matchParentSize())
        if (failed) {
            Surface(Modifier.matchParentSize(), color = MaterialTheme.colorScheme.surfaceVariant) {
                Box(contentAlignment = Alignment.Center) {
                    Text(stringResource(R.string.chat_map_unavailable), color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
            }
        }
    }
}

private fun hasLocationPermission(context: Context): Boolean =
    listOf(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION).any {
        ContextCompat.checkSelfPermission(context, it) == PackageManager.PERMISSION_GRANTED
    }

/**
 * Device location, as LocationOffloadHandler resolves it: the newest last-known fix across enabled
 * providers, else (API 30+) one fresh fix with a short timeout. Null when unavailable.
 */
@SuppressLint("MissingPermission") // Callers check hasLocationPermission; SecurityException is caught.
private suspend fun deviceLocation(context: Context): LatLon? = withContext(Dispatchers.IO) {
    if (!hasLocationPermission(context)) return@withContext null
    val lm = context.getSystemService(Context.LOCATION_SERVICE) as? LocationManager ?: return@withContext null
    val enabled = runCatching { lm.allProviders.filter { runCatching { lm.isProviderEnabled(it) }.getOrDefault(false) } }
        .getOrDefault(emptyList())
    val last = enabled.mapNotNull { runCatching { lm.getLastKnownLocation(it) }.getOrNull() }.maxByOrNull { it.time }
    val loc = last ?: if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) freshFix(lm, enabled) else null
    loc?.let { LatLon(it.latitude, it.longitude) }
}

@RequiresApi(Build.VERSION_CODES.R)
@SuppressLint("MissingPermission")
private suspend fun freshFix(lm: LocationManager, enabled: List<String>): Location? {
    // Same order as LocationOffloadHandler (NETWORK > FUSED > GPS), sharing one time budget:
    // a provider that yields nothing (e.g. network with no coverage) must not starve GPS.
    val ordered = listOf(LocationManager.NETWORK_PROVIDER, "fused", LocationManager.GPS_PROVIDER).filter { it in enabled }
    if (ordered.isEmpty()) return null
    val perProviderMs = (FRESH_FIX_TIMEOUT_MS / ordered.size).coerceAtLeast(1_500L)
    for (provider in ordered) {
        val loc = withTimeoutOrNull(perProviderMs) {
            suspendCancellableCoroutine<Location?> { cont ->
                val cancel = CancellationSignal()
                cont.invokeOnCancellation { cancel.cancel() }
                runCatching {
                    lm.getCurrentLocation(provider, cancel, { it.run() }) { l -> if (cont.isActive) cont.resume(l) }
                }.onFailure { if (cont.isActive) cont.resume(null) }
            }
        }
        if (loc != null) return loc
    }
    return null
}

private fun Context.openExternal(uri: String, chooser: Boolean) {
    val intent = Intent(Intent.ACTION_VIEW, Uri.parse(uri))
    try {
        startActivity(if (chooser) Intent.createChooser(intent, null) else intent)
    } catch (_: ActivityNotFoundException) {
        // Nothing can handle it; the button is a no-op rather than a crash.
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun ChatMapFullScreen(
    block: MapBlock, routes: List<LoadedRoute>, selected: Int, onSelect: (Int) -> Unit, onDismiss: () -> Unit,
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var showSteps by remember { mutableStateOf(false) }
    // Only when location permission is already granted; this view never requests it.
    val canLocate = remember { hasLocationPermission(context) }
    var map by remember { mutableStateOf<MapLibreMap?>(null) }
    var me by remember { mutableStateOf<LatLon?>(null) }
    LaunchedEffect(canLocate) { if (canLocate) me = deviceLocation(context) }
    val route = routes.getOrNull(selected)?.file
    val googleUrl = MapLinks.googleMapsUrl(block, route)
    val target = MapLinks.target(block, route)
    RichFullScreenDialog(onDismiss = onDismiss) {
        Box(Modifier.weight(1f).fillMaxWidth()) {
            ChatMapView(block, routes, selected, interactive = true, Modifier.matchParentSize(),
                me = me, onMapReady = { map = it })
            if (canLocate) {
                SenkoCircleButton(
                    Icons.Default.MyLocation, stringResource(R.string.chat_map_my_location),
                    onClick = {
                        scope.launch {
                            val loc = deviceLocation(context) ?: me ?: return@launch
                            me = loc
                            map?.let { m ->
                                m.animateCamera(CameraUpdateFactory.newLatLngZoom(LatLng(loc.lat, loc.lon),
                                    maxOf(m.cameraPosition.zoom, RECENTER_MIN_ZOOM)))
                            }
                        }
                    },
                    modifier = Modifier.align(Alignment.TopEnd).padding(8.dp),
                )
            }
            SenkoCloseButton(onDismiss, Modifier.align(Alignment.TopStart).padding(SenkoSpace.s8), description = stringResource(R.string.chat_map_close))
            Text(
                ATTRIBUTION,
                style = MaterialTheme.typography.labelSmall,
                modifier = Modifier.align(Alignment.BottomEnd).padding(6.dp)
                    .clip(RoundedCornerShape(SenkoRadius.xs))
                    .background(MaterialTheme.colorScheme.surface.copy(alpha = 0.75f))
                    .padding(horizontal = 4.dp),
            )
        }
        Column(Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            if (route != null) {
                Text(MapLinks.summary(route), style = MaterialTheme.typography.titleSmall)
            }
            if (routes.size > 1) {
                SenkoSegmented(
                    options = routes.indices.map { i -> i to stringResource(R.string.chat_map_route_n, i + 1) },
                    selection = selected,
                    onSelect = onSelect,
                )
            }
            // Wraps: with their icons the three actions no longer fit one phone row.
            FlowRow(horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
                if (route != null && route.steps.isNotEmpty()) {
                    SenkoActionButton(stringResource(R.string.chat_map_steps), Icons.AutoMirrored.Filled.FormatListBulleted,
                        { showSteps = true }, kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact)
                }
                if (googleUrl != null) {
                    SenkoActionButton(stringResource(R.string.chat_map_open_google), Icons.Default.Map,
                        { context.openExternal(googleUrl, chooser = false) }, kind = SenkoActionKind.Secondary,
                        size = SenkoActionSize.Compact)
                }
                if (target != null) {
                    SenkoActionButton(stringResource(R.string.chat_map_open_in), Icons.AutoMirrored.Filled.OpenInNew,
                        { context.openExternal(MapLinks.geoUri(target), chooser = true) }, kind = SenkoActionKind.Secondary,
                        size = SenkoActionSize.Compact)
                }
            }
        }
        if (showSteps && route != null) {
            SenkoDialog(
                title = stringResource(R.string.chat_map_steps),
                text = null,
                actions = listOf(SenkoDialogAction(stringResource(android.R.string.ok), Icons.Default.Check) { showSteps = false }),
                onDismiss = { showSteps = false },
            ) {
                // Keyed by index (the LazyColumn default): instructions repeat ("Turn right").
                LazyColumn {
                    items(route.steps.size) { i ->
                        val s = route.steps[i]
                        Text("${s.instruction} (${s.distanceM} m)", Modifier.padding(vertical = 4.dp))
                    }
                }
            }
        }
    }
}
