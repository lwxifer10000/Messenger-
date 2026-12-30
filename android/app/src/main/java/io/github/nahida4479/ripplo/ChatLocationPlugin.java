package io.github.nahida4479.ripplo;

import android.Manifest;
import android.hardware.GeomagneticField;
import android.hardware.Sensor;
import android.hardware.SensorEvent;
import android.hardware.SensorEventListener;
import android.hardware.SensorManager;
import android.view.Surface;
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

/** Location requests and user-initiated live sessions. A chat preview can reuse a precise fix up to five seconds old. */
public final class ChatLocationPlugin implements FlutterPlugin, ActivityAware,
        MethodChannel.MethodCallHandler, PluginRegistry.RequestPermissionsResultListener,
        LocationListener, Runnable {
    private static final int REQUEST = 0x4c43;
    private static final String GPS = LocationManager.GPS_PROVIDER;
    private final Handler timer = new Handler(Looper.getMainLooper());
    private ActivityPluginBinding host;
    private MethodChannel channel;
    private MethodChannel.Result pending;
    private final Runnable locationEnded;
    public ChatLocationPlugin(Runnable locationEnded) {
        this.locationEnded = locationEnded;
    }
    private MethodChannel events;
    private MethodChannel radarEvents;
    private LocationManager radarManager;
    private LocationListener radarListener;
    private String radarToken;
    private boolean radarFirst;

    private void stopRadar() {
        LocationListener previous = radarListener;
        radarListener = null;
        LiveLocationService.unwatch(previous);
        radarToken = null;
        if (previous != null && radarManager != null) {
            try { radarManager.removeUpdates(previous); } catch (RuntimeException ignored) {}
        }
        radarManager = null;
    }

    private boolean followRadar(String token, boolean map, String live) {
        stopRadar();
        if (host == null || token == null || (!precise() && (!map ||
                host.getActivity().checkSelfPermission(Manifest.permission.ACCESS_COARSE_LOCATION)
                != PackageManager.PERMISSION_GRANTED))) return false;
        try {
            radarManager = host.getActivity().getSystemService(LocationManager.class);
            if (radarManager == null) return false;
            java.util.Set<String> providers = new java.util.HashSet<>();
            radarToken = token;
            radarListener = new LocationListener() {
                private long last = SystemClock.elapsedRealtimeNanos();
                private float accuracy = Float.MAX_VALUE;
                private final NavigationReadings.MapUpdates updates = new NavigationReadings.MapUpdates();
                @Override public void onLocationChanged(Location fix) {
                    long at = fix.getElapsedRealtimeNanos();
                    if (radarListener != this || !attached || host == null || at <= last ||
                        !NavigationReadings.fresh(last, at, SystemClock.elapsedRealtimeNanos()) ||
                        !fix.hasAccuracy() || !Float.isFinite(fix.getAccuracy()) ||
                        fix.getAccuracy() <= 0 || !(Math.abs(fix.getLatitude()) <= 90) ||
                        !(Math.abs(fix.getLongitude()) <= 180)) return;
                    if (map && at - last < 3_000_000_000L && fix.getAccuracy() > accuracy * 2) return;
                    accuracy = fix.getAccuracy();
                    last = at;
                    if (map && live == null &&
                            !updates.forward(at, fix.getLatitude(), fix.getLongitude(), accuracy)) return;
                    radarEvents.invokeMethod("position", Arrays.asList(token, fix.getLatitude(),
                        fix.getLongitude(), (double)fix.getAccuracy(),
                        (SystemClock.elapsedRealtimeNanos() - at) / 1_000_000L));
                }
                @Override public void onProviderEnabled(String provider) {
                    if (this == radarListener) providers.add(provider);
                }
                @Override public void onProviderDisabled(String provider) {
                    if (this == radarListener && providers.remove(provider) && providers.isEmpty()) {
                        stopRadar();
                        radarEvents.invokeMethod("disabled", token);
                    }
                }
            };
            if (live != null) {
                if (LiveLocationService.watch(live, radarListener)) return true;
            } else {
                for (String provider : new String[]{GPS, LocationManager.NETWORK_PROVIDER,
                        LocationManager.FUSED_PROVIDER}) {
                    if (GPS.equals(provider) ? !precise() : !map) continue;
                    try {
                        if (!radarManager.isProviderEnabled(provider)) continue;
                        radarManager.requestLocationUpdates(provider, 1000L, 0f, radarListener, Looper.getMainLooper());
                        providers.add(provider);
                    } catch (RuntimeException unavailable) { /* Try the remaining providers. */ }
                }
                if (!providers.isEmpty()) return true;
            }
            stopRadar();
            return false;
        } catch (RuntimeException unavailable) {
            stopRadar();
            return false;
        }
    }
    private long requestedAt;
    private MethodCall launch;
    private String owned;
    private boolean attached;
    private LocationManager manager;
    private long started;
    private Location best;
    private boolean chatPoint;
    private final java.util.Set<String> providers = new java.util.HashSet<>();
    private final NavigationReadings orientation = new NavigationReadings();
    private void noHeading() {
        orientation.reset();
        channel.invokeMethod("heading", null);
    }
    private SensorManager sensors;
    private float declination;
    private long compassStarted;
    private final SensorEventListener compass = new SensorEventListener() {
        private long previous;
        @Override public void onAccuracyChanged(Sensor sensor, int accuracy) {}
        @Override public void onSensorChanged(SensorEvent event) {
            // Do not display a reading queued before a mode switch or unlock.
            if (host == null || sensors == null || event.timestamp < compassStarted ||
                    event.timestamp - previous < 100000000L) return;
            previous = event.timestamp;
            if (event.accuracy <= SensorManager.SENSOR_STATUS_UNRELIABLE ||
                    event.values.length < 3 || SystemClock.elapsedRealtimeNanos() - event.timestamp > 2000000000L) {
                noHeading();
                return;
            }
            float[] matrix = new float[9];
            SensorManager.getRotationMatrixFromVector(matrix, event.values);
            int rotation = host.getActivity().getWindowManager().getDefaultDisplay().getRotation();
            int x = SensorManager.AXIS_X, y = SensorManager.AXIS_Y;
            if (rotation == Surface.ROTATION_90) {
                x = SensorManager.AXIS_Y; y = SensorManager.AXIS_MINUS_X;
            } else if (rotation == Surface.ROTATION_180) {
                x = SensorManager.AXIS_MINUS_X; y = SensorManager.AXIS_MINUS_Y;
            } else if (rotation == Surface.ROTATION_270) {
                x = SensorManager.AXIS_MINUS_Y; y = SensorManager.AXIS_X;
            }
            float[] screen = new float[9];
            float error = event.values.length > 4 ? event.values[4] : -1;
            if (!SensorManager.remapCoordinateSystem(matrix, x, y, screen) ||
                    !NavigationReadings.reliable(screen[1], screen[4], error)) {
                noHeading();
                return;
            }
            double azimuth = Math.toDegrees(SensorManager.getOrientation(screen, new float[3])[0]);
            channel.invokeMethod("heading", Double.isFinite(azimuth)
                    ? orientation.smooth((azimuth + declination + 360) % 360, event.timestamp, rotation) : null);
        }
    };
    private boolean registerCompass(int type) {
        try {
            Sensor sensor = sensors.getDefaultSensor(type);
            return sensor != null && sensors.registerListener(compass, sensor, SensorManager.SENSOR_DELAY_UI);
        } catch (RuntimeException ignored) {
            return false;
        }
    }

    private void stopCompass() {
        if (sensors != null) sensors.unregisterListener(compass);
        sensors = null;
        orientation.reset();
    }

    @Override public void onAttachedToEngine(FlutterPluginBinding binding) {
        channel = new MethodChannel(binding.getBinaryMessenger(), "messenger/chat_location");
        attached = true;
        radarEvents = new MethodChannel(binding.getBinaryMessenger(), "messenger/radar_gps");
        events = new MethodChannel(binding.getBinaryMessenger(), "messenger/live_events");
        channel.setMethodCallHandler(this);
    }

    @Override public void onDetachedFromEngine(FlutterPluginBinding binding) {
        stopRadar();
        stopCompass();
        finish("cancelled", null);
        attached = false;
        LiveLocationService.stop(owned);
        channel.setMethodCallHandler(null);
    }

    @Override public void onAttachedToActivity(ActivityPluginBinding binding) {
        host = binding;
        binding.addRequestPermissionsResultListener(this);
    }

    @Override public void onDetachedFromActivity() {
        stopRadar();
        stopCompass();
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
        return precise() || (chatPoint && host != null &&
                host.getActivity().checkSelfPermission(Manifest.permission.ACCESS_COARSE_LOCATION)
                == PackageManager.PERMISSION_GRANTED);
    }

    private boolean precise() {
        return host != null && host.getActivity().checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION)
                == PackageManager.PERMISSION_GRANTED;
    }

    // Read Android's existing time estimates. Never start GPS or make a
    // network request to correct a clock, and never trust a peer's offset.
    private static Long clockOffset() {
        if (android.os.Build.VERSION.SDK_INT >= 33) {
            try {
                return SystemClock.currentNetworkTimeClock().millis() - System.currentTimeMillis();
            } catch (RuntimeException unavailable) {
                // No network time since boot. A satellite fix may be available.
            }
        }
        try {
            return SystemClock.currentGnssTimeClock().millis() - System.currentTimeMillis();
        } catch (RuntimeException unavailable) {
            return null;
        }
    }

    @Override public void onMethodCall(MethodCall call, MethodChannel.Result result) {
        if ("liveClockOffset".equals(call.method)) {
            result.success(clockOffset());
        } else if ("livePermissionPending".equals(call.method)) {
            String token = call.argument("token");
            boolean same = launch != null && pending != null && token != null &&
                    token.equals(launch.argument("token")) && host != null;
            // A lost activity callback must neither strand the grant nor
            // bypass Android permissions. Only resume our original request.
            if (same && host.getActivity().hasWindowFocus()) {
                if (authorized()) locate();
                else finish("permission", null);
            }
            // locate/finish complete the original Future. Let Dart consume
            // that result even if the foreground service has not started yet.
            result.success(same);
        } else if ("liveHealth".equals(call.method)) {
            result.success(LiveLocationService.healthy(call.argument("token"))
                    ? "running" : "stopped");
        } else if ("liveFix".equals(call.method)) {
            result.success(LiveLocationService.sample(call.argument("token"), Boolean.TRUE.equals(call.argument("fresh"))));
        } else if ("liveStop".equals(call.method)) {
            String token = call.argument("token");
            if (launch != null && token != null && token.equals(launch.argument("token"))) finish("cancelled", null);
            LiveLocationService.stop(token);
            result.success(null);
        } else if ("radarStart".equals(call.method)) {
            result.success(followRadar(call.argument("token"), Boolean.TRUE.equals(call.argument("map")), call.argument("live")));
        } else if ("radarStop".equals(call.method)) {
            if (radarToken != null && radarToken.equals(call.argument("token"))) stopRadar();
            result.success(null);
        } else if ("stopCompass".equals(call.method)) {
            stopCompass();
            result.success(null);
        } else if ("startCompass".equals(call.method)) {
            stopCompass();
            if (host == null) { result.success(false); return; }
            // A standalone compass needs no GPS fix and shows magnetic north.
            Number lat = call.argument("lat"), lon = call.argument("lon");
            declination = lat == null || lon == null ? 0 :
                    new GeomagneticField(lat.floatValue(), lon.floatValue(), 0,
                            System.currentTimeMillis()).getDeclination();
            sensors = (SensorManager)host.getActivity().getSystemService(Context.SENSOR_SERVICE);
            compassStarted = SystemClock.elapsedRealtimeNanos();
            boolean active = sensors != null && (registerCompass(Sensor.TYPE_ROTATION_VECTOR)
                    || registerCompass(Sensor.TYPE_GEOMAGNETIC_ROTATION_VECTOR));
            if (!active) stopCompass();
            result.success(active);
        } else if ("cancel".equals(call.method)) {
            finish("cancelled", null);
            result.success(null);
        } else if (!"current".equals(call.method) && !"liveStart".equals(call.method)) {
            result.notImplemented();
        } else if (pending != null || host == null) {
            result.error("unavailable", null, null);
        } else {
            requestedAt = SystemClock.elapsedRealtime();
            launch = "liveStart".equals(call.method) ? call : null;
            radarFirst = launch == null && Boolean.TRUE.equals(call.argument("radar"));
            chatPoint = launch == null && Boolean.TRUE.equals(call.argument("chatPoint"));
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
        if (launch != null) {
            MethodCall request = launch;
            launch = null;
            MethodChannel.Result result = pending;
            pending = null;
            Activity activity = host.getActivity();
            String token = request.argument("token");
            Number ms = request.argument("duration");
            long left = ms == null ? 0 : ms.longValue() - (SystemClock.elapsedRealtime() - requestedAt);
            if (token == null || LiveLocationService.running() || (ms != null && (left <= 0 || left > 86400000L))) {
                result.error("unavailable", null, null);
                return;
            }
            try {
                LocationManager provider = activity.getSystemService(LocationManager.class);
                if (provider == null || !provider.isLocationEnabled() ||
                        !provider.isProviderEnabled(GPS)) {
                    result.error("disabled", null, null);
                    return;
                }
                owned = LiveLocationService.owner = token;
                LiveLocationService.stopped = () -> {
                    owned = null;
                    try {
                        if (attached) events.invokeMethod("stopped", token);
                    } finally {
                        locationEnded.run();
                    }
                };
                activity.startForegroundService(new android.content.Intent(activity, LiveLocationService.class)
                        .putExtra("token", token)
                        .putExtra("end", ms == null ? Long.MAX_VALUE : SystemClock.elapsedRealtime() + left)
                        .putExtra("title", (String) request.argument("title"))
                        .putExtra("stop", (String) request.argument("stop")));
                result.success(true);
            } catch (RuntimeException e) {
                owned = null;
                LiveLocationService.stopped = null;
                LiveLocationService.stop(token);
                result.error("unavailable", null, null);
            }
            return;
        }
        try {
            manager = (LocationManager) host.getActivity().getSystemService(Context.LOCATION_SERVICE);
            if (manager == null || !manager.isLocationEnabled()) {
                finish("disabled", null);
                return;
            }
            started = SystemClock.elapsedRealtimeNanos();
            timer.postDelayed(this, radarFirst || chatPoint ? 12000 : 45000);
            // Keep radar/radio GPS-only. A one-off chat pin can also use
            // Android's configured providers, including approximate access.
            if (precise()) subscribe(GPS);
            if (chatPoint) {
                subscribe(LocationManager.NETWORK_PROVIDER);
                subscribe(LocationManager.FUSED_PROVIDER);
            }
            if (chatPoint || radarFirst) {
                for (String provider : new java.util.ArrayList<>(providers)) {
                    Location cached;
                    try {
                        cached = manager.getLastKnownLocation(provider);
                    } catch (IllegalArgumentException | SecurityException unavailable) {
                        continue;
                    }
                    if (cached != null && cached.hasAccuracy() &&
                            NavigationReadings.recentPreview(cached.getAccuracy(),
                                    cached.getElapsedRealtimeNanos(), SystemClock.elapsedRealtimeNanos()) &&
                            Math.abs(cached.getLatitude()) <= 90 && Math.abs(cached.getLongitude()) <= 180) {
                        finish(null, cached);
                        return;
                    }
                }
            }
            if (providers.isEmpty()) finish(precise() ? "unavailable" : "permission", null);
        } catch (SecurityException e) {
            finish("permission", null);
        } catch (RuntimeException e) {
            finish("unavailable", null);
        }
    }

    private void subscribe(String provider) {
        try {
            if (!manager.isProviderEnabled(provider)) return;
            manager.requestLocationUpdates(provider, 0, 0, this, Looper.getMainLooper());
            providers.add(provider);
        } catch (IllegalArgumentException | SecurityException unavailable) {
            // Optional providers can be absent or blocked independently.
        }
    }

    @Override public void onLocationChanged(Location location) {
        if (!providers.contains(location.getProvider())) return;
        long stamp = location.getElapsedRealtimeNanos();
        if (manager == null || !NavigationReadings.fresh(started, stamp, SystemClock.elapsedRealtimeNanos()) ||
                !Double.isFinite(location.getLatitude()) || !Double.isFinite(location.getLongitude()) ||
                Math.abs(location.getLatitude()) > 90 || Math.abs(location.getLongitude()) > 180 ||
                !location.hasAccuracy() || !NavigationReadings.prefer(location.getAccuracy(), stamp,
                best == null ? Float.POSITIVE_INFINITY : best.getAccuracy(),
                best == null ? 0 : best.getElapsedRealtimeNanos())) return;
        // The original request deadline remains in force. A poor first fix
        // opens one short refinement window, never a rolling timeout.
        if (best == null) timer.postDelayed(this, chatPoint ? 900 : NavigationReadings.REFINE_MS);
        best = new Location(location);
        if (radarFirst || best.getAccuracy() <= (chatPoint ? 25 : NavigationReadings.GOOD_FIX_METRES)) finish(null, best);
    }

    @Override public void onProviderDisabled(String provider) {
        if (providers.remove(provider) && providers.isEmpty()) finish("disabled", null);
    }
    @Override public void onProviderEnabled(String provider) {}
    @Override public void onStatusChanged(String provider, int status, Bundle extras) {}
    @Override public void run() {
        if (best != null && NavigationReadings.fresh(started, best.getElapsedRealtimeNanos(),
                SystemClock.elapsedRealtimeNanos())) finish(null, best);
        else finish("timeout", null);
    }

    private void finish(String error, Location location) {
        launch = null;
        providers.clear();
        timer.removeCallbacks(this);
        best = null;
        if (manager != null) {
            try { manager.removeUpdates(this); } catch (RuntimeException ignored) {}
            manager = null;
        }
        MethodChannel.Result result = pending;
        pending = null;
        if (result == null) return;
        if (location == null) result.error(error, null, null);
        else if (radarFirst) result.success(Arrays.asList(location.getLatitude(), location.getLongitude(),
                location.hasAccuracy() ? (double) location.getAccuracy() : null,
                Math.max(0L, SystemClock.elapsedRealtimeNanos() - location.getElapsedRealtimeNanos()) / 1_000_000L));
        else result.success(Arrays.asList(location.getLatitude(), location.getLongitude(),
                location.hasAccuracy() ? (double) location.getAccuracy() : null));
    }
}
