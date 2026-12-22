// SPDX-License-Identifier: Apache-2.0

package android.nspanel.home;

import android.app.Activity;
import android.app.ActivityManager;
import android.content.ActivityNotFoundException;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.content.pm.ResolveInfo;
import android.graphics.Insets;
import android.graphics.drawable.Drawable;
import android.os.Bundle;
import android.provider.Settings;
import android.util.Log;
import android.util.TypedValue;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.view.WindowInsets;
import android.widget.ArrayAdapter;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.ListView;
import android.widget.TextView;

import java.util.ArrayList;
import java.util.List;

/**
 * The home screen of the panel: Home Assistant. Home opens the Home Assistant
 * app; Home while it is in front shows a plain list of the apps, and Home from
 * the list or from another app opens Home Assistant again. Without Home
 * Assistant, the list.
 *
 * <p>The app is the one in the global setting {@link #SETTING} (a package
 * name), or else the first of {@link #HOME_ASSISTANT} installed.
 */
public class HomeActivity extends Activity {
    private static final String TAG = "NSPanelHome";

    static final String SETTING = "nspanel_home_app";

    // The Home Assistant companion app: the build without Google services, or
    // the full one.
    private static final String[] HOME_ASSISTANT = {
            "io.homeassistant.companion.android.minimal",
            "io.homeassistant.companion.android",
    };

    // Whether this process opened the home app: once, at boot, and not again
    // when the list is recreated (by a change of the dark theme, for example).
    private static boolean sOpened;

    private ListView mList;
    // Whether the list was on screen, from onResume to onStop. Not onStart: an
    // activity brought back from stopped is started before onNewIntent, and
    // resumed after it.
    private boolean mVisible;

    private static final class App {
        final CharSequence label;
        final Drawable icon;
        final Intent intent;

        App(CharSequence label, Drawable icon, Intent intent) {
            this.label = label;
            this.icon = icon;
            this.intent = intent;
        }
    }

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        mList = new ListView(this);
        mList.setClipToPadding(false);
        mList.setOnApplyWindowInsetsListener((view, insets) -> {
            Insets bars = insets.getInsets(WindowInsets.Type.systemBars());
            view.setPadding(bars.left, bars.top, bars.right, bars.bottom);
            return WindowInsets.CONSUMED;
        });
        mList.setOnItemClickListener((parent, view, position, id) ->
                open(((App) parent.getItemAtPosition(position)).intent));
        setContentView(mList);
        if (!sOpened) {
            sOpened = true;
            openHomeApp();
        }
    }

    @Override
    protected void onStart() {
        super.onStart();
        mList.setAdapter(new AppAdapter(this, loadApps()));
    }

    @Override
    protected void onResume() {
        super.onResume();
        mVisible = true;
    }

    @Override
    protected void onStop() {
        super.onStop();
        mVisible = false;
    }

    @Override
    protected void onNewIntent(Intent intent) {
        super.onNewIntent(intent);
        // Home: the list stays if the home app was in front, else the home app.
        if (mVisible || !isLastTask(homeApp())) {
            openHomeApp();
        }
    }

    /** The package of the home app, or null if none is installed. */
    private String homeApp() {
        String setting = Settings.Global.getString(getContentResolver(), SETTING);
        if (setting != null && getPackageManager().getLaunchIntentForPackage(setting) != null) {
            return setting;
        }
        for (String packageName : HOME_ASSISTANT) {
            if (getPackageManager().getLaunchIntentForPackage(packageName) != null) {
                return packageName;
            }
        }
        return null;
    }

    private void openHomeApp() {
        String packageName = homeApp();
        if (packageName == null) {
            Log.i(TAG, "No home app installed: the list of apps");
            return;
        }
        open(getPackageManager().getLaunchIntentForPackage(packageName));
    }

    private void open(Intent intent) {
        intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_RESET_TASK_IF_NEEDED);
        try {
            startActivity(intent);
        } catch (ActivityNotFoundException e) {
            Log.w(TAG, "Cannot open " + intent, e);
        }
    }

    /**
     * Whether the most recent task, the one in front before Home, is the
     * package's. Recent tasks leave out the home task.
     */
    private boolean isLastTask(String packageName) {
        if (packageName == null) {
            return false;
        }
        List<ActivityManager.RecentTaskInfo> tasks = getSystemService(ActivityManager.class)
                .getRecentTasks(1, ActivityManager.RECENT_IGNORE_UNAVAILABLE);
        if (tasks.isEmpty()) {
            return false;
        }
        Intent baseIntent = tasks.get(0).baseIntent;
        ComponentName base = baseIntent != null ? baseIntent.getComponent() : null;
        return base != null && packageName.equals(base.getPackageName());
    }

    /** The apps with a launcher activity, the home app first, then by name. */
    private List<App> loadApps() {
        PackageManager pm = getPackageManager();
        Intent main = new Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER);
        String homeApp = homeApp();
        List<App> apps = new ArrayList<>();
        for (ResolveInfo info : pm.queryIntentActivities(main, 0)) {
            Intent intent = new Intent(main).setClassName(info.activityInfo.packageName,
                    info.activityInfo.name);
            apps.add(new App(info.loadLabel(pm), info.loadIcon(pm), intent));
        }
        apps.sort((a, b) -> {
            boolean aHome = a.intent.getComponent().getPackageName().equals(homeApp);
            boolean bHome = b.intent.getComponent().getPackageName().equals(homeApp);
            if (aHome != bHome) {
                return aHome ? -1 : 1;
            }
            return a.label.toString().compareToIgnoreCase(b.label.toString());
        });
        return apps;
    }

    /** A row per app: its icon and name. */
    private static final class AppAdapter extends ArrayAdapter<App> {
        private final int mIconSize;
        private final int mPadding;

        AppAdapter(Context context, List<App> apps) {
            super(context, 0, apps);
            mIconSize = dp(context, 40);
            mPadding = dp(context, 12);
        }

        @Override
        public View getView(int position, View convertView, ViewGroup parent) {
            LinearLayout row = (LinearLayout) convertView;
            if (row == null) {
                row = new LinearLayout(getContext());
                row.setGravity(Gravity.CENTER_VERTICAL);
                row.setPadding(mPadding, mPadding, mPadding, mPadding);
                ImageView icon = new ImageView(getContext());
                row.addView(icon, new LinearLayout.LayoutParams(mIconSize, mIconSize));
                TextView label = new TextView(getContext());
                label.setTextSize(TypedValue.COMPLEX_UNIT_SP, 18);
                label.setPadding(mPadding, 0, 0, 0);
                row.addView(label);
            }
            App app = getItem(position);
            ((ImageView) row.getChildAt(0)).setImageDrawable(app.icon);
            ((TextView) row.getChildAt(1)).setText(app.label);
            return row;
        }

        private static int dp(Context context, int value) {
            return Math.round(TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, value,
                    context.getResources().getDisplayMetrics()));
        }
    }
}
