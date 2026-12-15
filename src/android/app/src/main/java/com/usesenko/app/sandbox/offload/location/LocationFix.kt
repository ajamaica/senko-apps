package com.usesenko.app.sandbox.offload

import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.os.Build
import android.os.CancellationSignal
import android.os.Looper
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executor
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicReference

internal class LocationFix(private val manager: LocationManager) {
    val enabled: List<String> = manager.allProviders.filter { runCatching { manager.isProviderEnabled(it) }.getOrDefault(false) }
    fun servicesEnabled(): Boolean = (Build.VERSION.SDK_INT < Build.VERSION_CODES.P || manager.isLocationEnabled) && enabled.isNotEmpty()

    fun acquire(seconds: Int): Location? {
        enabled.mapNotNull(::lastKnown).maxByOrNull { it.time }?.let { return it }
        val providers = listOf(LocationManager.NETWORK_PROVIDER, LocationManager.GPS_PROVIDER).filter { it in enabled }
        val waitMillis = maxOf(1500L, seconds.toLong() * 1000 / maxOf(1, providers.size))
        for (provider in providers) fresh(provider, waitMillis)?.let { return it }
        return null
    }

    private fun lastKnown(provider: String): Location? = try {
        manager.getLastKnownLocation(provider)
    } catch (_: SecurityException) {
        null
    } catch (_: Exception) {
        null
    }

    private fun fresh(provider: String, waitMillis: Long): Location? {
        val delivered = AtomicReference<Location?>()
        val complete = CountDownLatch(1)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val cancellation = CancellationSignal()
            try {
                // A callback only publishes a value and releases the waiter. It needs no owned worker thread.
                manager.getCurrentLocation(provider, cancellation, Executor { it.run() }) {
                    delivered.set(it)
                    complete.countDown()
                }
                complete.await(waitMillis, TimeUnit.MILLISECONDS)
            } catch (_: SecurityException) {
                // Permission may be revoked after the caller's initial check.
            } catch (failure: InterruptedException) {
                Thread.currentThread().interrupt()
            } catch (_: Exception) {
                // Try the next enabled provider.
            } finally {
                cancellation.cancel()
            }
        } else {
            val listener = object : LocationListener {
                override fun onLocationChanged(location: Location) {
                    delivered.set(location)
                    complete.countDown()
                }
                override fun onStatusChanged(provider: String?, status: Int, extras: android.os.Bundle?) = Unit
                override fun onProviderEnabled(provider: String) = Unit
                override fun onProviderDisabled(provider: String) = Unit
            }
            try {
                @Suppress("DEPRECATION")
                manager.requestSingleUpdate(provider, listener, Looper.getMainLooper())
                complete.await(waitMillis, TimeUnit.MILLISECONDS)
            } catch (_: SecurityException) {
                // Permission may be revoked after the caller's initial check.
            } catch (failure: InterruptedException) {
                Thread.currentThread().interrupt()
            } catch (_: Exception) {
                // Try the next enabled provider.
            } finally {
                runCatching { manager.removeUpdates(listener) }
            }
        }
        return delivered.get()
    }
}
