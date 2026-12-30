package io.github.nahida4479.ripplo;

/** Decision rules for foreground GPS and orientation readings. */
final class NavigationReadings {
    static final int REFINE_MS = 3500;
    static final float GOOD_FIX_METRES = 6;
    private static final long SECOND = 1_000_000_000L;

    // One-off chat previews only. Live, compass and radio require a new fix.
    static boolean recentPreview(float accuracy, long stamp, long now) {
        return stamp > 0 && stamp <= now && now - stamp <= 5 * SECOND &&
                accuracy > 0 && accuracy <= 25;
    }

    static boolean fresh(long start, long stamp, long now) {
        return stamp >= start && stamp <= now && now - stamp <= 10 * SECOND;
    }

    // Per map listener. Refresh a stationary fix before its 15 s UI expiry,
    // even if the provider keeps returning exactly the same coordinates.
    static final class MapUpdates {
        private long sent;
        private double latitude, longitude, radius;

        boolean forward(long stamp, double lat, double lon, float accuracy) {
            double metres = Math.ceil(accuracy);
            if (sent != 0 && stamp - sent < 4 * SECOND &&
                    latitude == lat && longitude == lon && radius == metres) return false;
            sent = stamp;
            latitude = lat;
            longitude = lon;
            radius = metres;
            return true;
        }
    }

    static boolean prefer(float accuracy, long stamp, float bestAccuracy, long bestStamp) {
        // Keep the most recent fix in a tie. Missing accuracy must never be
        // treated as a one-metre radius in the UI.
        return Float.isFinite(accuracy) && accuracy > 0 &&
                (accuracy < bestAccuracy || (accuracy == bestAccuracy && stamp > bestStamp));
    }

    // The top edge of a nearly upright screen has no useful horizontal
    // direction. The optional Android error estimate is in radians, -1 if unknown.
    static boolean reliable(float east, float north, float error) {
        return Float.isFinite(east) && Float.isFinite(north) &&
                east * east + north * north >= 0.067 &&
                Float.isFinite(error) && error <= Math.PI / 6;
    }

    private double angle = Double.NaN;
    private long time;
    private int rotation;

    void reset() { angle = Double.NaN; }

    double smooth(double bearing, long stamp, int displayRotation) {
        // Average only small changes on the shortest arc. Follow an actual
        // turn immediately and never blend across rotations or sensor gaps.
        if (Double.isFinite(angle) && stamp > time && stamp - time < SECOND &&
                rotation == displayRotation) {
            double delta = (bearing - angle + 540) % 360 - 180;
            double tau = Math.abs(delta) < 8 ? 0.24 : 0.065;
            double gain = Math.abs(delta) >= 30 ? 1 :
                    1 - Math.exp(-(stamp - time) / (SECOND * tau));
            bearing = angle + gain * delta;
        }
        time = stamp;
        rotation = displayRotation;
        angle = (bearing + 360) % 360;
        return angle;
    }
}
