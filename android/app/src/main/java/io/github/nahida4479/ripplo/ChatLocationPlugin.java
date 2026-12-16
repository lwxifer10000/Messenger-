package io.github.nahida4479.ripplo;

import android.Manifest;
import android.app.Activity;
import android.content.Context;
import android.content.pm.PackageManager;
import android.location.Location;
import android.location.LocationListener;
import android.location.LocationManager;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.os.SystemClock;
import io.flutter.embedding.engine.plugins.FlutterPlugin;
import io.flutter.embedding.engine.plugins.activity.ActivityAware;
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;
import io.flutter.plugin.common.PluginRegistry;
import java.util.Arrays;

/** One foreground GPS fix. Never read a cached position or request background access. */
public final class ChatLocationPlugin implements FlutterPlugin, ActivityAware,
        MethodChannel.MethodCallHandler, PluginRegistry.RequestPermissionsResultListener,
        LocationListener, Runnable {
    private static final int REQUEST = 0x4c43;
    private static final String GPS = LocationManager.GPS_PROVIDER;
    private final Handler timer = new Handler(Looper.getMainLooper());
    private ActivityPluginBinding host;
    private MethodChannel channel;
    private MethodChannel.Result pending;
    private LocationManager manager;
    private long started;

    @Override public void onAttachedToEngine(FlutterPluginBinding binding) {
        channel = new MethodChannel(binding.getBinaryMessenger(), "messenger/chat_location");
        channel.setMethodCallHandler(this);
    }

    @Override public void onDetachedFromEngine(FlutterPluginBinding binding) {
        finish("cancelled", null);
        channel.setMethodCallHandler(null);
    }

    @Override public void onAttachedToActivity(ActivityPluginBinding binding) {
        host = binding;
        binding.addRequestPermissionsResultListener(this);
    }

    @Override public void onDetachedFromActivity() {
        finish("cancelled", null);
        host.removeRequestPermissionsResultListener(this);
        host = null;
    }

    @Override public void onDetachedFromActivityForConfigChanges() {
        onDetachedFromActivity();
    }

    @Override public void onReattachedToActivityForConfigChanges(ActivityPluginBinding binding) {
        onAttachedToActivity(binding);
    }

    private boolean authorized() {
        return host != null && host.getActivity().checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION)
                == PackageManager.PERMISSION_GRANTED;
    }

    @Override public void onMethodCall(MethodCall call, MethodChannel.Result result) {
        if ("cancel".equals(call.method)) {
            finish("cancelled", null);
            result.success(null);
        } else if (!"current".equals(call.method)) {
            result.notImplemented();
        } else if (pending != null || host == null) {
            result.error("unavailable", null, null);
        } else {
            pending = result;
            if (authorized()) {
                locate();
            } else {
                try {
                    Activity activity = host.getActivity();
                    activity.requestPermissions(new String[]{Manifest.permission.ACCESS_COARSE_LOCATION,
                            Manifest.permission.ACCESS_FINE_LOCATION}, REQUEST);
                } catch (RuntimeException e) {
                    finish("permission", null);
                }
            }
        }
    }

    @Override public boolean onRequestPermissionsResult(int code, String[] permissions, int[] grants) {
        if (code != REQUEST) return false;
        if (pending != null) {
            if (authorized()) locate();
            else finish("permission", null);
        }
        return true;
    }

    private void locate() {
        try {
            manager = (LocationManager) host.getActivity().getSystemService(Context.LOCATION_SERVICE);
            if (manager == null || !manager.isProviderEnabled(GPS)) {
                finish("disabled", null);
                return;
            }
            started = SystemClock.elapsedRealtimeNanos();
            timer.postDelayed(this, 45000);
            manager.requestLocationUpdates(GPS, 0, 0, this, Looper.getMainLooper());
        } catch (SecurityException e) {
            finish("permission", null);
        } catch (RuntimeException e) {
            finish("unavailable", null);
        }
    }

    @Override public void onLocationChanged(Location location) {
        if (manager == null || location.getElapsedRealtimeNanos() < started) return;
        finish(null, location);
    }

    @Override public void onProviderDisabled(String provider) { finish("disabled", null); }
    @Override public void onProviderEnabled(String provider) {}
    @Override public void onStatusChanged(String provider, int status, Bundle extras) {}
    @Override public void run() { finish("timeout", null); }

    private void finish(String error, Location location) {
        timer.removeCallbacks(this);
        if (manager != null) {
            try { manager.removeUpdates(this); } catch (SecurityException ignored) {}
            manager = null;
        }
        MethodChannel.Result result = pending;
        pending = null;
        if (result == null) return;
        if (location == null) result.error(error, null, null);
        else result.success(Arrays.asList(location.getLatitude(), location.getLongitude(),
                location.hasAccuracy() ? (double) location.getAccuracy() : null));
    }
}
