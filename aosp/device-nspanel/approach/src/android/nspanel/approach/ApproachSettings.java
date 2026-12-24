// SPDX-License-Identifier: Apache-2.0

package android.nspanel.approach;

import android.content.Context;
import android.provider.Settings;

import java.util.List;

/**
 * The settings of the screen on approach and at night (Settings, Display,
 * Screen on approach): global settings, like the panel's other settings
 * (nspanel_location, nspanel_home_app).
 */
final class ApproachSettings {
    /** Whether someone in front of the panel turns its screen on: 1 (the default) or 0. */
    static final String APPROACH = "nspanel_approach";

    /** Whether the screen turns off while a mode silences notifications: 1 (the default) or 0. */
    static final String NIGHT_MODE = "nspanel_night_mode";

    /** How near someone has to be: low, normal (the default) or high. */
    static final String SENSITIVITY = "nspanel_proximity_sensitivity";

    static final String[] KEYS = {APPROACH, NIGHT_MODE, SENSITIVITY};

    /**
     * The sensors HAL reads the sensitivity from this property (sensors/Sensor.cpp), whose
     * SELinux type lets this app set it (sepolicy/system_ext).
     */
    static final String SENSITIVITY_PROPERTY = "nspanel.proximity.sensitivity";

    private static final String DEFAULT_SENSITIVITY = "normal";
    private static final List<String> SENSITIVITIES = List.of("low", "normal", "high");

    private ApproachSettings() {
    }

    static boolean isApproachOn(Context context) {
        return Settings.Global.getInt(context.getContentResolver(), APPROACH, 1) != 0;
    }

    static boolean isNightModeOn(Context context) {
        return Settings.Global.getInt(context.getContentResolver(), NIGHT_MODE, 1) != 0;
    }

    static String getSensitivity(Context context) {
        String value = Settings.Global.getString(context.getContentResolver(), SENSITIVITY);

        // Unset is null, which List.of's contains() does not accept.
        return value != null && SENSITIVITIES.contains(value) ? value : DEFAULT_SENSITIVITY;
    }
}
