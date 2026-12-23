// SPDX-License-Identifier: Apache-2.0

package android.nspanel.approach;

import android.content.ContentResolver;
import android.os.Bundle;
import android.provider.Settings;

import androidx.preference.PreferenceDataStore;
import androidx.preference.PreferenceFragmentCompat;

import com.android.settingslib.collapsingtoolbar.CollapsingToolbarBaseActivity;

/**
 * Settings, Display, Screen on approach (the activity's meta-data in the
 * manifest puts it there): the screen on when someone approaches, the
 * proximity sensor's sensitivity, and the screen off at night. The app follows
 * the settings (ApproachApplication).
 */
public class ApproachSettingsActivity extends CollapsingToolbarBaseActivity {
    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);

        if (savedInstanceState == null) {
            getSupportFragmentManager()
                    .beginTransaction()
                    .replace(com.android.settingslib.collapsingtoolbar.R.id.content_frame,
                            new SettingsFragment())
                    .commitNow();
        }
    }

    /** The preferences (res/xml/approach_settings.xml), kept in global settings. */
    public static class SettingsFragment extends PreferenceFragmentCompat {
        @Override
        public void onCreatePreferences(Bundle savedInstanceState, String rootKey) {
            getPreferenceManager().setPreferenceDataStore(
                    new GlobalSettingsStore(requireContext().getContentResolver()));
            setPreferencesFromResource(R.xml.approach_settings, rootKey);
        }
    }

    /** Preferences as global settings: a switch as 1 or 0, a list as its value. */
    private static class GlobalSettingsStore extends PreferenceDataStore {
        private final ContentResolver mResolver;

        GlobalSettingsStore(ContentResolver resolver) {
            mResolver = resolver;
        }

        @Override
        public boolean getBoolean(String key, boolean defValue) {
            return Settings.Global.getInt(mResolver, key, defValue ? 1 : 0) != 0;
        }

        @Override
        public void putBoolean(String key, boolean value) {
            Settings.Global.putInt(mResolver, key, value ? 1 : 0);
        }

        @Override
        public String getString(String key, String defValue) {
            String value = Settings.Global.getString(mResolver, key);
            return value != null ? value : defValue;
        }

        @Override
        public void putString(String key, String value) {
            Settings.Global.putString(mResolver, key, value);
        }
    }
}
