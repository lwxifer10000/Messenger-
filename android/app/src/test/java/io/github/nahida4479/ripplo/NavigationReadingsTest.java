package io.github.nahida4479.ripplo;

import org.junit.Test;
import static org.junit.Assert.*;

public class NavigationReadingsTest {
    @Test public void stationaryMapKeepsFreshnessAndForwardsChangesImmediately() {
        NavigationReadings.MapUpdates events = new NavigationReadings.MapUpdates();
        long step = 1_000_000_000L;
        int sent = 0;
        for (int i = 1; i <= 60; i++) {
            if (events.forward(i * step, 45, 27, i % 2 == 0 ? 5.2f : 5.8f)) sent++;
        }
        assertEquals(15, sent);
        assertTrue(events.forward(60 * step + 1, 45.01, 27, 5.8f));
        assertTrue(events.forward(60 * step + 2, 45.01, 27, 2.8f));
        assertTrue(events.forward(60 * step + 3, 45.01, 27.01, 2.8f));
        assertFalse(events.forward(60 * step + 4, 45.01, 27.01, 2.8f));
        assertTrue(new NavigationReadings.MapUpdates().forward(60 * step + 5, 45.01, 27.01, 2.8f));
    }

    @Test public void previewRequiresRecentAccurateFix() {
        long now = 12_000_000_000L;
        assertTrue(NavigationReadings.recentPreview(25, now - 5_000_000_000L, now));
        assertFalse(NavigationReadings.recentPreview(1, now - 5_000_000_001L, now));
        assertFalse(NavigationReadings.recentPreview(26, now, now));
        assertFalse(NavigationReadings.recentPreview(Float.NaN, now, now));
        assertFalse(NavigationReadings.recentPreview(1, now + 1, now));
    }

    @Test public void rejectsOldAndFutureGpsPositions() {
        long now = 40_000_000_000L;
        assertFalse(NavigationReadings.fresh(now - 20, now - 21, now));
        assertFalse(NavigationReadings.fresh(0, now + 1, now));
        assertFalse(NavigationReadings.fresh(0, now - 11_000_000_000L, now));
        assertTrue(NavigationReadings.fresh(now - 20, now - 2, now));
    }

    @Test public void refinementKeepsBestKnownRadius() {
        float best = Float.POSITIVE_INFINITY;
        int selected = -1;
        float[] fixes = {Float.NaN, 0, -1, 45, 13, 29, 13, 5, 1};
        for (int i = 0; i < fixes.length; i++) {
            if (NavigationReadings.prefer(fixes[i], i, best, selected)) {
                best = fixes[i];
                selected = i;
            }
            if (i == 5) assertEquals(4, selected);
            if (i == 6) assertEquals(6, selected);
            if (best <= NavigationReadings.GOOD_FIX_METRES) break;
        }
        assertEquals(7, selected);
        assertEquals(5, best, 0);
    }

    @Test public void nearNorthNeverSwingsSouth() {
        NavigationReadings n = new NavigationReadings();
        n.smooth(359, 0, 0);
        double h = n.smooth(1, 100_000_000L, 0);
        assertTrue(h > 359 && h < 360);
        n.reset();
        n.smooth(1, 0, 0);
        h = n.smooth(359, 100_000_000L, 0);
        assertTrue(h > 0 && h < 1);
    }

    @Test public void turnsRotationGapsAndResetsAreImmediate() {
        NavigationReadings n = new NavigationReadings();
        n.smooth(80, 0, 0);
        assertEquals(180, n.smooth(180, 100_000_000L, 0), 0.001);
        assertEquals(184, n.smooth(184, 200_000_000L, 1), 0.001);
        assertEquals(181, n.smooth(181, 1_500_000_000L, 1), 0.001);
        n.reset();
        assertEquals(179, n.smooth(179, 1_600_000_000L, 1), 0.001);
    }

    @Test public void rejectsUprightPhoneAndVeryImpreciseHeading() {
        assertFalse(NavigationReadings.reliable(0, 0.05f, 0.03f));
        assertFalse(NavigationReadings.reliable(1, 0, 0.9f));
        assertFalse(NavigationReadings.reliable(1, Float.NaN, -1));
        assertTrue(NavigationReadings.reliable(0, -1, 0.2f));
        assertTrue(NavigationReadings.reliable(1, 0, -1));
    }
}
