package com.usesenko.app.sandbox.offload

import android.content.Context
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.os.Handler
import android.os.HandlerThread
import com.usesenko.app.logging.AppLogger
import com.usesenko.app.sandbox.NativeOffloadHandler
import com.usesenko.app.sandbox.NativeOffloadRequest
import com.usesenko.app.sandbox.NativeOffloadResult
import com.usesenko.app.ui.chat.blocks.sense.SenseBlock
import org.json.JSONArray
import org.json.JSONObject

/**
 * android-sensors — one snapshot of the phone's motion and environment sensors, as context for the
 * agent (is the phone still, in a pocket, face down, which way is it pointing, how high are we).
 *
 * Mirrors apple-sensors (NativeOffloads/SensorsOffload.m): same subcommands, flags and output keys.
 * The readings and their classification follow the ```sense block contract
 * (src/shared/blocks/sense/README.md); `--block` adds that block as `sense_block`.
 *
 * Android has no activity classifier without Google Play services, so `activity` is always
 * unavailable here; `motion` (from the accelerometer) is the platform-neutral signal.
 *
 * Usage:
 *   android-sensors [snapshot] [--duration MS] [--block]
 *   android-sensors list
 */
class SensorsOffloadHandler(private val context: Context) : NativeOffloadHandler {

    override fun handle(request: NativeOffloadRequest): NativeOffloadResult {
        val args = OffloadArgs(request.argv.drop(1), setOf("block"))
        if (args.hasFlag("h", "help")) return NativeOffloadResult(0, HELP)
        OffloadGate.enforce("sensors", "android-sensors", args, request)?.let { return it }

        val sm = context.getSystemService(Context.SENSOR_SERVICE) as? SensorManager
            ?: return error("service_unavailable", "SensorManager not available on this device", args)
        return try {
            when (val sub = args.positional.firstOrNull() ?: "snapshot") {
                "snapshot" -> {
                    val duration = (args.getInt("duration") ?: DEFAULT_DURATION_MS).coerceIn(MIN_DURATION_MS, MAX_DURATION_MS)
                    val out = snapshot(sm, duration, args.hasFlag("block"))
                    NativeOffloadResult(0, OffloadOutput.formatBody(out.toString(2), args) + "\n")
                }
                "list" -> NativeOffloadResult(0, OffloadOutput.formatBody(list(sm).toString(2), args) + "\n")
                else -> NativeOffloadResult(2, "android-sensors: unknown subcommand '$sub'\n$HELP")
            }
        } catch (e: Throwable) {
            AppLogger.warning(TAG, "uncaught: ${e.message}")
            error("internal", e.message ?: "unknown", args)
        }
    }

    private fun error(code: String, message: String, args: OffloadArgs): NativeOffloadResult {
        val body = JSONObject().put("error", code).put("message", message).toString()
        return NativeOffloadResult(1, OffloadOutput.formatBody(body, args) + "\n")
    }

    // ── list ─────────────────────────────────────────────────────

    private fun list(sm: SensorManager): JSONObject {
        val sensors = JSONObject()
        for ((name, type) in LISTED) {
            val s = sm.getDefaultSensor(type)
            sensors.put(name, if (s == null) JSONObject().put("available", false) else JSONObject()
                .put("available", true)
                .put("name", s.name)
                .put("vendor", s.vendor))
        }
        return JSONObject()
            .put("sensors", sensors)
            .put("activity_available", false)
    }

    // ── snapshot ─────────────────────────────────────────────────

    /** Everything collected during the sampling window. Touched only on the sensor thread until [done]. */
    private class Samples {
        val gravity = SensorMath.VectorStats()
        val linear = SensorMath.VectorStats()
        val accel = SensorMath.VectorStats()
        var rotation: FloatArray? = null
        var magnetic: DoubleArray? = null
        var pressureSum = 0.0
        var pressureCount = 0
        var light: Double? = null
        var proximity: Float? = null
    }

    private fun snapshot(sm: SensorManager, durationMs: Int, includeBlock: Boolean): JSONObject {
        val samples = Samples()
        val proximitySensor = sm.getDefaultSensor(Sensor.TYPE_PROXIMITY)
        val wanted = listOfNotNull(
            sm.getDefaultSensor(Sensor.TYPE_GRAVITY),
            sm.getDefaultSensor(Sensor.TYPE_LINEAR_ACCELERATION),
            sm.getDefaultSensor(Sensor.TYPE_ACCELEROMETER),
            sm.getDefaultSensor(Sensor.TYPE_ROTATION_VECTOR),
            sm.getDefaultSensor(Sensor.TYPE_MAGNETIC_FIELD),
            sm.getDefaultSensor(Sensor.TYPE_PRESSURE),
            sm.getDefaultSensor(Sensor.TYPE_LIGHT),
            proximitySensor,
        )
        val listener = object : SensorEventListener {
            override fun onSensorChanged(e: SensorEvent) {
                val v = e.values
                when (e.sensor.type) {
                    Sensor.TYPE_GRAVITY -> samples.gravity.add(v[0].toDouble(), v[1].toDouble(), v[2].toDouble())
                    Sensor.TYPE_LINEAR_ACCELERATION -> samples.linear.add(v[0].toDouble(), v[1].toDouble(), v[2].toDouble())
                    Sensor.TYPE_ACCELEROMETER -> samples.accel.add(v[0].toDouble(), v[1].toDouble(), v[2].toDouble())
                    Sensor.TYPE_ROTATION_VECTOR -> samples.rotation = v.copyOf()
                    Sensor.TYPE_MAGNETIC_FIELD -> samples.magnetic = doubleArrayOf(v[0].toDouble(), v[1].toDouble(), v[2].toDouble())
                    Sensor.TYPE_PRESSURE -> { samples.pressureSum += v[0]; samples.pressureCount++ }
                    Sensor.TYPE_LIGHT -> samples.light = v[0].toDouble()
                    Sensor.TYPE_PROXIMITY -> samples.proximity = v[0]
                }
            }
            override fun onAccuracyChanged(sensor: Sensor, accuracy: Int) {}
        }
        val thread = HandlerThread("android-sensors").apply { start() }
        try {
            val handler = Handler(thread.looper)
            for (s in wanted) sm.registerListener(listener, s, SensorManager.SENSOR_DELAY_GAME, handler)
            Thread.sleep(durationMs.toLong())
            sm.unregisterListener(listener)
            // Drain callbacks already queued on the sensor thread before reading the samples.
            val drained = java.util.concurrent.CountDownLatch(1)
            handler.post { drained.countDown() }
            drained.await(500, java.util.concurrent.TimeUnit.MILLISECONDS)
        } finally {
            sm.unregisterListener(listener)
            thread.quitSafely()
        }

        // Gravity: the dedicated sensor, else the accelerometer mean (the phone is roughly still on average).
        val up = samples.gravity.mean() ?: samples.accel.mean()
        val rms = samples.linear.rmsMagnitude() ?: samples.accel.rmsDeviation()
        val rotation = samples.rotation?.let { SensorMath.rotationMatrixFromVector(it) }
            ?: up?.let { g -> samples.magnetic?.let { SensorMath.rotationMatrix(g, it) } }
        val pressure = if (samples.pressureCount > 0) samples.pressureSum / samples.pressureCount else null
        val proximity = samples.proximity?.let { v ->
            // Most proximity sensors are binary: 0 when covered, maximumRange when clear.
            if (v < (proximitySensor?.maximumRange ?: 5f)) "near" else "far"
        }

        val block = SenseBlock(
            timeMs = System.currentTimeMillis(),
            motion = rms?.let { SenseBlock.motion(it) },
            orientation = up?.let { SenseBlock.orientation(it[0], it[1], it[2]) },
            headingDeg = rotation?.let { SenseBlock.heading(SensorMath.headingDegrees(it)) },
            pressureHpa = pressure?.let { Math.round(it * 10) / 10.0 }?.takeIf { it in SenseBlock.PRESSURE_RANGE },
            altitudeM = pressure?.let { Math.round(SensorMath.pressureAltitude(it)).toDouble() }?.takeIf { it in SenseBlock.ALTITUDE_RANGE },
            lightLux = samples.light?.let { Math.round(it).toDouble() }?.takeIf { it in SenseBlock.LIGHT_RANGE },
            proximity = proximity,
        )
        val out = block.toJson()
        out.remove("v")
        val unavailable = JSONArray().put("activity")
        for (r in listOf("motion", "orientation", "heading_deg", "pressure_hpa", "altitude_m", "light_lux", "proximity")) {
            if (!out.has(r)) unavailable.put(r)
        }
        out.put("unavailable", unavailable)
        rms?.let { out.put("accel_rms_ms2", Math.round(it * 100) / 100.0) }
        if (out.has("heading_deg")) out.put("heading_reference", "magnetic")
        if (out.has("altitude_m")) out.put("altitude_source", "pressure_standard_atmosphere")
        out.put("sample_ms", durationMs)
        if (includeBlock) {
            out.put("sense_block", if (block.readings.isEmpty()) "" else block.fencedMarkdown())
        }
        return out
    }

    companion object {
        private const val TAG = "SensorsOffload"
        private const val DEFAULT_DURATION_MS = 1000
        private const val MIN_DURATION_MS = 200
        private const val MAX_DURATION_MS = 5000

        private val LISTED = listOf(
            "accelerometer" to Sensor.TYPE_ACCELEROMETER,
            "gravity" to Sensor.TYPE_GRAVITY,
            "linear_acceleration" to Sensor.TYPE_LINEAR_ACCELERATION,
            "gyroscope" to Sensor.TYPE_GYROSCOPE,
            "rotation_vector" to Sensor.TYPE_ROTATION_VECTOR,
            "magnetometer" to Sensor.TYPE_MAGNETIC_FIELD,
            "barometer" to Sensor.TYPE_PRESSURE,
            "light" to Sensor.TYPE_LIGHT,
            "proximity" to Sensor.TYPE_PROXIMITY,
            "ambient_temperature" to Sensor.TYPE_AMBIENT_TEMPERATURE,
            "humidity" to Sensor.TYPE_RELATIVE_HUMIDITY,
            "step_counter" to Sensor.TYPE_STEP_COUNTER,
        )

        private val HELP = """
            android-sensors — snapshot of the phone's motion and environment sensors

            Usage:
              android-sensors [snapshot] [--duration MS] [--block]
                  Samples the sensors for MS milliseconds (200-5000, default 1000) and prints:
                    time          when the snapshot was taken
                    motion        still | moving | vigorous (how much the phone moved)
                    orientation   face_up | face_down | portrait | portrait_upside_down |
                                  landscape_left | landscape_right
                    heading_deg   magnetic heading of the phone's top edge (0 = north)
                    pressure_hpa  barometric pressure
                    altitude_m    altitude from pressure (standard atmosphere; weather shifts it)
                    light_lux     ambient light
                    proximity     near (sensor covered: pocket, face down, at the ear) | far
                    unavailable   readings this device cannot provide (activity is iOS-only)
                  --block adds sense_block, a ```sense card to paste verbatim in your reply.
              android-sensors list
                  Which sensors this device has.

            Location comes from android-location.
        """.trimIndent() + "\n"
    }
}
