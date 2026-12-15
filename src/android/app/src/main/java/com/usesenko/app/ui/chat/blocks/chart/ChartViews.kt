package com.usesenko.app.ui.chat.blocks.chart

import com.usesenko.app.ui.theme.ChatColors
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.patrykandpatrick.vico.compose.cartesian.CartesianChartHost
import com.patrykandpatrick.vico.compose.cartesian.axis.rememberAxisGuidelineComponent
import com.patrykandpatrick.vico.compose.cartesian.axis.rememberBottom
import com.patrykandpatrick.vico.compose.cartesian.axis.rememberStart
import com.patrykandpatrick.vico.compose.cartesian.layer.grouped
import com.patrykandpatrick.vico.compose.cartesian.layer.point
import com.patrykandpatrick.vico.compose.cartesian.layer.rememberColumnCartesianLayer
import com.patrykandpatrick.vico.compose.cartesian.layer.rememberLine
import com.patrykandpatrick.vico.compose.cartesian.layer.rememberLineCartesianLayer
import com.patrykandpatrick.vico.compose.cartesian.marker.rememberDefaultCartesianMarker
import com.patrykandpatrick.vico.compose.cartesian.rememberCartesianChart
import com.patrykandpatrick.vico.compose.cartesian.rememberVicoScrollState
import com.patrykandpatrick.vico.compose.cartesian.rememberVicoZoomState
import com.patrykandpatrick.vico.compose.common.component.rememberLineComponent
import com.patrykandpatrick.vico.compose.common.component.rememberShapeComponent
import com.patrykandpatrick.vico.compose.common.component.rememberTextComponent
import com.patrykandpatrick.vico.compose.common.fill
import com.patrykandpatrick.vico.compose.common.insets
import com.patrykandpatrick.vico.core.cartesian.Zoom
import com.patrykandpatrick.vico.core.cartesian.axis.HorizontalAxis
import com.patrykandpatrick.vico.core.cartesian.axis.VerticalAxis
import com.patrykandpatrick.vico.core.cartesian.data.CartesianChartModel
import com.patrykandpatrick.vico.core.cartesian.data.CartesianValueFormatter
import com.patrykandpatrick.vico.core.cartesian.data.ColumnCartesianLayerModel
import com.patrykandpatrick.vico.core.cartesian.data.LineCartesianLayerModel
import com.patrykandpatrick.vico.core.cartesian.layer.CartesianLayer
import com.patrykandpatrick.vico.core.cartesian.layer.ColumnCartesianLayer
import com.patrykandpatrick.vico.core.cartesian.layer.LineCartesianLayer
import com.patrykandpatrick.vico.core.cartesian.marker.DefaultCartesianMarker
import com.patrykandpatrick.vico.core.common.shape.CorneredShape
import com.usesenko.app.R
import com.usesenko.app.ui.chat.blocks.RichBlockRenderer
import com.usesenko.app.ui.chat.blocks.RichCard
import com.usesenko.app.ui.components.SenkoCloseButton
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.chat.blocks.RichFullScreenDialog
import com.usesenko.app.ui.direction.KeepLtr

/** Series colors; iOS uses the same values (ChartPalette in ChartBlockViews.swift). */
object ChartPalette {
    // style: exception (Markdown and code: chart series colours, rich-card data)
    val colors = listOf(Color(0xFF3B82F6), Color(0xFFF59E0B), Color(0xFF10B981), Color(0xFFEF4444))
    fun color(index: Int): Color = colors[index % colors.size]
}

object ChartBlockRenderer : RichBlockRenderer {
    override val language = "chart"
    override val maxBytes = ChartBlock.MAX_BYTES
    @Composable override fun Render(body: String): Boolean = ChartCard(body)
}

/**
 * Chart for a [ChartSpec]. Give it a bounded height; it adds a 20 dp legend row for > 1 series.
 * [interactive]: scrub marker with values and pinch zoom/scroll on the x axis (full screen);
 * otherwise static (inline cards, whose tap target sits on top anyway).
 */
@Composable
fun RichChart(spec: ChartSpec, interactive: Boolean, modifier: Modifier = Modifier) {
    val plot = remember(spec) { ChartPlot(spec) }
    val model = remember(plot, spec.kind) { vicoModel(plot, spec.kind) }
    val colors = plot.series.indices.map(ChartPalette::color)
    val layer: CartesianLayer<*> = if (spec.kind == ChartKind.BAR) {
        val thickness = 8.dp
        rememberColumnCartesianLayer(
            columnProvider = ColumnCartesianLayer.ColumnProvider.series(
                colors.map { rememberLineComponent(fill = fill(it), thickness = thickness, shape = CorneredShape.rounded(allPercent = 40)) },
            ),
            // Bars of all series at an x fill 80% of the step; thickness and gap scale together under zoom.
            columnCollectionSpacing = plot.barGroupSpacing(thickness.value).dp,
            mergeMode = { ColumnCartesianLayer.MergeMode.grouped(0.dp) },
        )
    } else {
        rememberLineCartesianLayer(
            lineProvider = LineCartesianLayer.LineProvider.series(colors.map { chartLine(spec.kind, it) }),
        )
    }
    val markerLabel = rememberTextComponent(
        color = MaterialTheme.colorScheme.onSurface,
        padding = insets(horizontal = 8.dp, vertical = 4.dp),
        background = rememberShapeComponent(fill(MaterialTheme.colorScheme.surfaceContainerHighest), CorneredShape.rounded(allDp = 6f)),
        lineCount = 5,
    )
    val markerFormatter = remember(plot) {
        DefaultCartesianMarker.ValueFormatter { _, targets -> targets.firstOrNull()?.let { plot.tooltip(it.x) }.orEmpty() }
    }
    val marker = if (interactive) {
        rememberDefaultCartesianMarker(label = markerLabel, valueFormatter = markerFormatter, guideline = rememberAxisGuidelineComponent())
    } else null
    val xFormatter = remember(plot) { CartesianValueFormatter { _, value, _ -> plot.label(value) } }
    val zoomState = rememberVicoZoomState(
        zoomEnabled = interactive,
        initialZoom = Zoom.Content,
        minZoom = Zoom.Content,
        maxZoom = remember(plot) { Zoom { context, dimensions, bounds -> Zoom.Content.getValue(context, dimensions, bounds) * plot.maxZoom.toFloat() } },
    )
    val itemPlacer = remember(plot, interactive, zoomState) {
        val base = if (interactive) 6 else 4
        HorizontalAxis.ItemPlacer.aligned(spacing = {
            // Zoom relative to the fitted chart; more labels as the visible window shrinks.
            val fit = zoomState.valueRange.start
            val relative = if (fit > 0f) (zoomState.value / fit).toDouble() else 1.0
            plot.labelSpacing(plot.axisLabelCount(base, relative))
        })
    }
    val getXStep = remember(plot) { { _: CartesianChartModel -> plot.step } }
    val chart = rememberCartesianChart(
        layer,
        startAxis = VerticalAxis.rememberStart(),
        bottomAxis = HorizontalAxis.rememberBottom(valueFormatter = xFormatter, itemPlacer = itemPlacer),
        marker = marker,
        getXStep = getXStep,
    )
    Column(modifier) {
        // The x axis runs left-to-right in every app language (Vico would mirror it); the legend below mirrors.
        KeepLtr {
            CartesianChartHost(
                chart = chart,
                model = model,
                modifier = Modifier.fillMaxWidth().weight(1f),
                scrollState = rememberVicoScrollState(scrollEnabled = interactive),
                zoomState = zoomState,
            )
        }
        if (plot.series.size > 1) ChartLegend(plot.series.map { it.name })
    }
}

@Composable
private fun chartLine(kind: ChartKind, color: Color): LineCartesianLayer.Line = when (kind) {
    ChartKind.AREA -> LineCartesianLayer.rememberLine(
        fill = LineCartesianLayer.LineFill.single(fill(color)),
        areaFill = LineCartesianLayer.AreaFill.single(fill(color.copy(alpha = 0.25f))),
    )
    ChartKind.POINT -> LineCartesianLayer.rememberLine(
        fill = LineCartesianLayer.LineFill.single(fill(Color.Transparent)),
        pointProvider = LineCartesianLayer.PointProvider.single(
            LineCartesianLayer.point(rememberShapeComponent(fill(color), CorneredShape.Pill), 6.dp),
        ),
    )
    else -> LineCartesianLayer.rememberLine(fill = LineCartesianLayer.LineFill.single(fill(color)))
}

private fun vicoModel(plot: ChartPlot, kind: ChartKind): CartesianChartModel =
    if (kind == ChartKind.BAR) {
        CartesianChartModel(ColumnCartesianLayerModel.build { plot.series.forEach { s -> series(s.points.map { it.x }, s.points.map { it.y }) } })
    } else {
        CartesianChartModel(LineCartesianLayerModel.build { plot.series.forEach { s -> series(s.points.map { it.x }, s.points.map { it.y }) } })
    }

@Composable
private fun ChartLegend(names: List<String>) {
    Row(
        Modifier.fillMaxWidth().height(20.dp),
        horizontalArrangement = Arrangement.spacedBy(12.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        names.forEachIndexed { i, name ->
            Row(Modifier.weight(1f, fill = false), verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                Box(Modifier.size(8.dp).clip(CircleShape).background(ChartPalette.color(i)))
                Text(name, style = MaterialTheme.typography.labelSmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        }
    }
}

/** Inline card for ```chart fences. Returns false (render as code) when the body is invalid. */
@Composable
fun ChartCard(body: String, modifier: Modifier = Modifier): Boolean {
    val spec = remember(body) { ChartBlock.parse(body) } ?: return false
    var fullScreen by remember { mutableStateOf(false) }
    RichCard(
        openLabel = stringResource(R.string.chat_chart_open),
        bodyHeight = ChartCardMetrics.bodyHeightDp(spec).dp,
        onOpen = { fullScreen = true },
        modifier = modifier,
    ) {
        Column(
            Modifier.fillMaxSize().background(ChatColors.secondaryBg).padding(12.dp),
            verticalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            spec.title?.let {
                Text(it, style = MaterialTheme.typography.titleSmall, maxLines = 1, overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.height(18.dp))
            }
            RichChart(spec, interactive = false, modifier = Modifier.fillMaxWidth().height(ChartCardMetrics.chartHeightDp(spec).dp))
        }
    }
    if (fullScreen) ChartFullScreen(spec) { fullScreen = false }
    return true
}

@Composable
private fun ChartFullScreen(spec: ChartSpec, onDismiss: () -> Unit) {
    val plot = remember(spec) { ChartPlot(spec) }
    RichFullScreenDialog(onDismiss = onDismiss) {
        Row(Modifier.fillMaxWidth().padding(start = 16.dp), verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f)) {
                Text(spec.title ?: stringResource(R.string.chat_chart_title_fallback),
                    style = MaterialTheme.typography.titleMedium, maxLines = 2, overflow = TextOverflow.Ellipsis)
                plot.axisCaption?.let {
                    Text(it, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
            }
            SenkoCloseButton(onDismiss, Modifier.padding(SenkoSpace.s8), description = stringResource(R.string.chat_chart_close))
        }
        RichChart(spec, interactive = true, modifier = Modifier.fillMaxWidth().height(320.dp).padding(horizontal = 12.dp))
        Text(stringResource(R.string.chat_chart_hint), style = MaterialTheme.typography.labelSmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.padding(horizontal = 16.dp, vertical = 4.dp))
        ChartDataTable(plot, spec.xLabel, Modifier.weight(1f))
    }
}

@Composable
private fun ChartDataTable(plot: ChartPlot, xLabel: String?, modifier: Modifier) {
    val header = listOf(xLabel ?: stringResource(R.string.chat_chart_x_fallback)) + plot.series.map { it.name }
    LazyColumn(modifier.fillMaxWidth().padding(horizontal = 16.dp)) {
        item { TableRow(header, bold = true) }
        items(plot.rows, key = { it.x }) { r ->
            HorizontalDivider()
            TableRow(listOf(r.label) + r.values.map { v -> v?.let(plot::formatY) ?: "–" }, bold = false)
        }
    }
}

@Composable
private fun TableRow(cells: List<String>, bold: Boolean) {
    Row(Modifier.fillMaxWidth().padding(vertical = 6.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        cells.forEachIndexed { i, cell ->
            Text(
                cell,
                style = MaterialTheme.typography.bodySmall,
                fontWeight = if (bold) FontWeight.SemiBold else null,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                textAlign = if (i == 0) TextAlign.Start else TextAlign.End,
                modifier = Modifier.weight(1f),
            )
        }
    }
}
