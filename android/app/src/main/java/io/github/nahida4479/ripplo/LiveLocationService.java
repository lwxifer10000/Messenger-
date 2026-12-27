package io.github.nahida4479.ripplo;

import android.Manifest;
import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.app.Service;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.content.pm.ServiceInfo;
import android.location.*;
import android.os.*;
import java.util.Arrays;

/** User-started only. No recipient or coordinates in intents, notifications or storage. */
public final class LiveLocationService extends Service implements LocationListener {
    private static final String CHANNEL = "live_position";
    private static final int NOTICE = 76521;
    static String owner;
    static Runnable stopped;
    private static LiveLocationService instance;
    private final Handler timer = new Handler(Looper.getMainLooper());
    private LocationManager gps;
    private Location point, anchor;
    private boolean stationary;
    private LocationListener preview;

    // All calls run on the main looper. Share the existing GPS registration
    // without changing the schedule for sending positions to the peer.
    static boolean watch(String token, LocationListener listener) {
        if (!healthy(token)) return false;
        LiveLocationService service = instance;
        service.preview = listener;
        try {
            service.requestFixes(service.stationary);
            return true;
        } catch (RuntimeException unavailable) {
            service.preview = null;
            return false;
        }
    }

    static void unwatch(LocationListener listener) {
        LiveLocationService service = instance;
        if (service == null || listener == null || service.preview != listener) return;
        service.preview = null;
        if (healthy(service.session)) {
            try { service.requestFixes(service.stationary); }
            catch (RuntimeException unavailable) { stop(service.session); }
        }
    }

    private void requestFixes(boolean idle) {
        if (checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) != PackageManager.PERMISSION_GRANTED) {
            throw new SecurityException("Precise location permission revoked");
        }
        LocationRequest.Builder request = new LocationRequest.Builder(preview != null ? 1000L : idle ? 8000L : 5000L)
                .setQuality(preview == null && idle ? LocationRequest.QUALITY_BALANCED_POWER_ACCURACY :
                        LocationRequest.QUALITY_HIGH_ACCURACY);
        if (end != Long.MAX_VALUE)
            request.setDurationMillis(Math.max(1L, end - SystemClock.elapsedRealtime()));
        gps.requestLocationUpdates(LocationManager.GPS_PROVIDER, request.build(), getMainExecutor(), this);
        stationary = idle;
    }
    private long startNanos, end;
    private String session;

    public static boolean running() { return owner != null; }

    static void stop(String token) {
        if (token == null || !token.equals(owner)) return;
        // A release clears the shared instance. Keep the retiring service
        // locally so stopSelf never dereferences null or a replacement.
        LiveLocationService service = instance;
        Runnable callback = stopped;
        owner = null;
        stopped = null;
        try {
            if (service != null) {
                try {
                    service.release();
                } finally {
                    service.stopSelf();
                }
            }
        } finally {
            if (callback != null) callback.run();
        }
    }

    static boolean healthy(String token) {
        LiveLocationService service = instance;
        if (token == null || !token.equals(owner) || service == null ||
                !token.equals(service.session) || service.gps == null ||
                SystemClock.elapsedRealtime() >= service.end) return false;
        try {
            return service.checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION)
                    == PackageManager.PERMISSION_GRANTED &&
                    service.gps.isProviderEnabled(LocationManager.GPS_PROVIDER);
        } catch (RuntimeException unavailable) {
            return false;
        }
    }

    static Object sample(String token, boolean fresh) {
        if (token == null || !token.equals(owner)) return false;
        LiveLocationService s = instance;
        if (s == null || !token.equals(s.session)) return null;
        if (SystemClock.elapsedRealtime() >= s.end ||
                s.checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) != PackageManager.PERMISSION_GRANTED) {
            stop(token);
            return false;
        }
        if (fresh && s.stationary) {
            try {
                s.requestFixes(false);
                s.anchor = null;
            } catch (RuntimeException unavailable) { stop(token); return false; }
        }
        Location l = s.point;
        long now = SystemClock.elapsedRealtimeNanos();
        if (l == null || !NavigationReadings.fresh(s.startNanos, l.getElapsedRealtimeNanos(),
                now)) return null;
        return Arrays.asList(l.getLatitude(), l.getLongitude(), (double) l.getAccuracy(),
                (now - l.getElapsedRealtimeNanos()) / 1_000_000L);
    }

    @Override public int onStartCommand(Intent intent, int flags, int startId) {
        String token = intent == null ? null : intent.getStringExtra("token");
        if (token == null || !token.equals(owner)) {
            if (owner == null) stopSelf(startId);
            return START_NOT_STICKY;
        }
        if ("stop".equals(intent.getAction())) {
            stop(token);
            return START_NOT_STICKY;
        }
        instance = this;
        session = token;
        startNanos = SystemClock.elapsedRealtimeNanos();
        end = intent.getLongExtra("end", 0);
        try {
            String title = intent.getStringExtra("title");
            NotificationManager nm = getSystemService(NotificationManager.class);
            nm.createNotificationChannel(new NotificationChannel(CHANNEL, title, NotificationManager.IMPORTANCE_LOW));
            Intent cancel = new Intent(this, LiveLocationService.class).setAction("stop")
                    .setData(android.net.Uri.fromParts("session", token, null)).putExtra("token", token);
            PendingIntent action = PendingIntent.getService(this, 0, cancel, PendingIntent.FLAG_IMMUTABLE);
            Notification.Builder b = new Notification.Builder(this, CHANNEL)
                    .setContentTitle(title).setSmallIcon(R.drawable.ic_stat_ripplo)
                    .setOngoing(true).setOnlyAlertOnce(true).setVisibility(Notification.VISIBILITY_PRIVATE)
                    .setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE)
                    .addAction(new Notification.Action.Builder((android.graphics.drawable.Icon)null,
                            intent.getStringExtra("stop"), action).build());
            if (end != Long.MAX_VALUE) {
                long left = Math.max(0, end - SystemClock.elapsedRealtime());
                b.setWhen(System.currentTimeMillis() + left).setUsesChronometer(true).setChronometerCountDown(true);
                timer.postDelayed(() -> stop(token), left);
            }
            startForeground(NOTICE, b.build(), ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION);
            gps = getSystemService(LocationManager.class);
            if (!gps.isProviderEnabled(LocationManager.GPS_PROVIDER) || SystemClock.elapsedRealtime() >= end)
                stop(token);
            else {
                anchor = null;
                requestFixes(false);
            }
        } catch (RuntimeException unavailable) {
            stop(token);
        }
        return START_NOT_STICKY;
    }

    @Override public void onLocationChanged(Location location) {
        if (SystemClock.elapsedRealtime() >= end) { stop(session); return; }
        if (instance != this || !session.equals(owner)) return;
        if (location.hasAccuracy() && location.getAccuracy() > 0 && !location.isMock()
                && (point == null || location.getElapsedRealtimeNanos() > point.getElapsedRealtimeNanos()))
        {
            point = new Location(location);
            if (preview != null) preview.onLocationChanged(point);
            if (anchor == null || anchor.distanceTo(point) > 10f ||
                    (point.hasSpeed() && point.getSpeed() > 1f)) anchor = point;
            boolean idle = point.getElapsedRealtimeNanos() - anchor.getElapsedRealtimeNanos() >= 30000000000L;
            if (idle != stationary) {
                try { requestFixes(idle); } catch (RuntimeException unavailable) { stop(session); }
            }
        }
    }
    @Override public void onProviderDisabled(String provider) { stop(session); }
    private void release() {
        timer.removeCallbacksAndMessages(null);
        if (gps != null) {
            try { gps.removeUpdates(this); } catch (RuntimeException ignored) {}
        }
        if (instance == this) instance = null;
        preview = null;
        point = anchor = null;
        gps = null;
        stopForeground(STOP_FOREGROUND_REMOVE);
    }
    @Override public void onDestroy() {
        if (instance == this) {
            // Android already owns destruction. Do not call stopSelf again.
            instance = null;
            try { release(); } finally { stop(session); }
        }
        super.onDestroy();
    }
    @Override public IBinder onBind(Intent intent) { return null; }
}
