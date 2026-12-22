// SPDX-License-Identifier: Apache-2.0

package android.nspanel.location;

import android.app.Service;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.database.ContentObserver;
import android.location.Location;
import android.location.LocationManager;
import android.location.provider.LocationProviderBase;
import android.location.provider.ProviderProperties;
import android.location.provider.ProviderRequest;
import android.os.Bundle;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;
import android.os.SystemClock;
import android.provider.Settings;
import android.util.Log;

import java.io.BufferedReader;
import java.io.IOException;
import java.io.InputStreamReader;
import java.nio.charset.StandardCharsets;
import java.util.HashMap;
import java.util.Map;
import java.util.TimeZone;

/**
 * The network location provider of the panel, which has no GPS and no Wi-Fi
 * or cell location service: a fixed location, as a panel in a wall stays
 * where it is. That is the coordinates in the global setting
 * {@link #SETTING} ("latitude,longitude" in degrees), or else the main city of
 * the time zone (Settings, Date &amp; time) by IANA's zone.tab, which is near
 * enough for sunrise and sunset (dark theme and Night Light on a schedule,
 * through Android's TwilightService). Without either it provides nothing.
 *
 * <p>The location is also the fused provider's last known location until it
 * has another: Settings only offers "sunset to sunrise" once
 * LocationManager.getLastLocation(), the fused provider's, has one, and the
 * fused provider only has one after a request.
 */
public class LocationService extends Service {
    private static final String TAG = "NSPanelLocation";

    static final String SETTING = "nspanel_location";

    // The accuracy reported for coordinates set, and for a time zone's city:
    // somewhere in its region.
    private static final float ACCURACY_SET_M = 100;
    private static final float ACCURACY_ZONE_M = 100_000;

    // While requested, at the requested interval, but at most this often.
    private static final long MIN_INTERVAL_MS = 60_000;

    // The fused provider's last location once more this long after the start:
    // early in boot location may not be on yet, which drops it.
    private static final long INJECT_AGAIN_MS = 60_000;

    private final Handler mHandler = new Handler(Looper.getMainLooper());
    private LocationManager mLocationManager;
    private Provider mProvider;
    // Time zone to coordinates (latitude, longitude), from zone.tab.
    private Map<String, double[]> mZones;
    private String mTimeZone;
    // The location to report, without its time; null if none.
    private Location mLocation;
    private ProviderRequest mRequest = ProviderRequest.EMPTY_REQUEST;

    private final Runnable mReport = new Runnable() {
        @Override
        public void run() {
            if (mLocation != null) {
                Location location = new Location(mLocation);
                location.setTime(System.currentTimeMillis());
                location.setElapsedRealtimeNanos(SystemClock.elapsedRealtimeNanos());
                mProvider.reportLocation(location);
            }
            mHandler.postDelayed(this, Math.max(mRequest.getIntervalMillis(), MIN_INTERVAL_MS));
        }
    };

    private final BroadcastReceiver mTimeZoneChanged = new BroadcastReceiver() {
        @Override
        public void onReceive(Context context, Intent intent) {
            String timeZone = intent.getStringExtra(Intent.EXTRA_TIMEZONE);
            mTimeZone = timeZone != null ? timeZone : TimeZone.getDefault().getID();
            update();
        }
    };

    private final ContentObserver mSettingChanged = new ContentObserver(mHandler) {
        @Override
        public void onChange(boolean selfChange) {
            update();
        }
    };

    private final class Provider extends LocationProviderBase {
        Provider() {
            super(LocationService.this, TAG, new ProviderProperties.Builder()
                    .setPowerUsage(ProviderProperties.POWER_USAGE_LOW)
                    .setAccuracy(ProviderProperties.ACCURACY_COARSE)
                    .build());
        }

        @Override
        public void onSetRequest(ProviderRequest request) {
            mHandler.post(() -> {
                mRequest = request;
                mHandler.removeCallbacks(mReport);
                if (request.isActive()) {
                    mReport.run();
                }
            });
        }

        @Override
        public void onFlush(OnFlushCompleteCallback callback) {
            callback.onFlushComplete();
        }

        @Override
        public void onSendExtraCommand(String command, Bundle extras) {
        }
    }

    @Override
    public void onCreate() {
        super.onCreate();
        mLocationManager = getSystemService(LocationManager.class);
        mProvider = new Provider();
        mZones = readZones();
        mTimeZone = TimeZone.getDefault().getID();
        registerReceiver(mTimeZoneChanged, new IntentFilter(Intent.ACTION_TIMEZONE_CHANGED),
                Context.RECEIVER_NOT_EXPORTED);
        getContentResolver().registerContentObserver(Settings.Global.getUriFor(SETTING), false,
                mSettingChanged);
        update();
        mHandler.postDelayed(this::injectFusedLocation, INJECT_AGAIN_MS);
    }

    @Override
    public IBinder onBind(Intent intent) {
        return mProvider.getBinder();
    }

    @Override
    public void onDestroy() {
        mHandler.removeCallbacksAndMessages(null);
        unregisterReceiver(mTimeZoneChanged);
        getContentResolver().unregisterContentObserver(mSettingChanged);
        super.onDestroy();
    }

    /** The location from the setting or the time zone, and reports it if requested. */
    private void update() {
        double[] coordinates = parseSetting(Settings.Global.getString(getContentResolver(),
                SETTING));
        float accuracy = ACCURACY_SET_M;
        if (coordinates != null) {
            Log.i(TAG, "Location from " + SETTING);
        } else {
            coordinates = mZones.get(mTimeZone);
            if (coordinates == null) {
                coordinates = mZones.get(android.icu.util.TimeZone.getCanonicalID(mTimeZone));
            }
            accuracy = ACCURACY_ZONE_M;
            Log.i(TAG, coordinates != null ? "Location of time zone " + mTimeZone
                    : "No location: " + SETTING + " unset, time zone " + mTimeZone
                    + " without one");
        }
        if (coordinates == null) {
            mLocation = null;
        } else {
            mLocation = new Location(LocationManager.NETWORK_PROVIDER);
            mLocation.setLatitude(coordinates[0]);
            mLocation.setLongitude(coordinates[1]);
            mLocation.setAccuracy(accuracy);
        }
        mProvider.setAllowed(mLocation != null);
        mHandler.removeCallbacks(mReport);
        if (mRequest.isActive()) {
            mReport.run();
        }
        injectFusedLocation();
    }

    /** The location as the fused provider's last location, if it has none. */
    private void injectFusedLocation() {
        if (mLocation == null) {
            return;
        }
        Location fused = new Location(mLocation);
        fused.setProvider(LocationManager.FUSED_PROVIDER);
        fused.setTime(System.currentTimeMillis());
        fused.setElapsedRealtimeNanos(SystemClock.elapsedRealtimeNanos());
        try {
            mLocationManager.injectLocation(fused);
        } catch (SecurityException e) {
            Log.w(TAG, "Cannot give the fused provider a last location", e);
        }
    }

    /** "latitude,longitude" in degrees, or null. */
    private static double[] parseSetting(String value) {
        if (value == null) {
            return null;
        }
        String[] parts = value.split(",");
        try {
            if (parts.length == 2) {
                double latitude = Double.parseDouble(parts[0].trim());
                double longitude = Double.parseDouble(parts[1].trim());
                if (Math.abs(latitude) <= 90 && Math.abs(longitude) <= 180) {
                    return new double[] {latitude, longitude};
                }
            }
        } catch (NumberFormatException e) {
            // Below.
        }
        Log.w(TAG, SETTING + " is not \"latitude,longitude\": " + value);
        return null;
    }

    /**
     * zone.tab: per line a country code, the coordinates of the time zone's
     * main city in ISO 6709 (+DDMM+DDDMM or +DDMMSS+DDDMMSS) and the time zone.
     */
    private Map<String, double[]> readZones() {
        Map<String, double[]> zones = new HashMap<>();
        try (BufferedReader reader = new BufferedReader(new InputStreamReader(
                getAssets().open("zone.tab"), StandardCharsets.US_ASCII))) {
            String line;
            while ((line = reader.readLine()) != null) {
                String[] fields = line.split("\t");
                if (line.startsWith("#") || fields.length < 3) {
                    continue;
                }
                int split = Math.max(fields[1].lastIndexOf('+'), fields[1].lastIndexOf('-'));
                zones.put(fields[2], new double[] {
                        angle(fields[1].substring(0, split), 2),
                        angle(fields[1].substring(split), 3)});
            }
        } catch (IOException | RuntimeException e) {
            Log.e(TAG, "Cannot read zone.tab", e);
        }
        return zones;
    }

    /** An ISO 6709 angle: a sign, degrees of the given digits, minutes and seconds. */
    private static double angle(String text, int degreeDigits) {
        int degrees = Integer.parseInt(text.substring(1, 1 + degreeDigits));
        int minutes = Integer.parseInt(text.substring(1 + degreeDigits, 3 + degreeDigits));
        int seconds = text.length() > 3 + degreeDigits
                ? Integer.parseInt(text.substring(3 + degreeDigits, 5 + degreeDigits)) : 0;
        double angle = degrees + minutes / 60.0 + seconds / 3600.0;
        return text.charAt(0) == '-' ? -angle : angle;
    }
}
