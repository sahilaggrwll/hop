package dev.hop;

import android.app.Notification;
import android.app.PendingIntent;
import android.app.Person;
import android.app.RemoteInput;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.content.pm.PackageManager;
import android.graphics.Bitmap;
import android.graphics.drawable.Drawable;
import android.graphics.drawable.Icon;
import android.os.BatteryManager;
import android.os.Bundle;
import android.os.Parcelable;
import android.os.SystemClock;
import android.service.notification.NotificationListenerService;
import android.service.notification.StatusBarNotification;
import java.util.HashMap;
import java.util.HashSet;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;
import org.json.JSONObject;

/**
 * Passes notifications to the Mac. Android keeps this service running for as long as the user
 * allows notification access, so the connection hangs off it too.
 */
public final class LinkService extends NotificationListenerService {
    private static final Set<String> SKIP = Set.of(
            Notification.CATEGORY_TRANSPORT, Notification.CATEGORY_PROGRESS, Notification.CATEGORY_SERVICE);

    PhonePlayer phonePlayer;
    private Calls calls;
    private Hub hub;
    private int level = -1;
    private boolean charging;
    /** What was last sent for each notification, so repeats stay quiet. */
    private final Map<String, String> shown = new HashMap<>();
    private final Set<String> ringing = new HashSet<>();
    /** Arrived while the Mac was away. The first one after it wakes is what brings the link back. */
    private final Map<String, Waiting> waiting = new LinkedHashMap<>();
    /** Just sent. If the Mac turns out to be gone, these never arrived. */
    private final Map<String, Waiting> justSent = new LinkedHashMap<>();

    private record Waiting(JSONObject message, long since) { }

    private final BroadcastReceiver receiver = new BroadcastReceiver() {
        @Override public void onReceive(Context context, Intent intent) {
            if (Intent.ACTION_SCREEN_ON.equals(intent.getAction())) hub.nudge();
            else readBattery(intent);
        }
    };

    @Override public void onListenerConnected() {
        if (hub != null) return;
        hub = Hub.get(this);
        phonePlayer = new PhonePlayer(this, hub);
        calls = new Calls(this);
        IntentFilter filter = new IntentFilter(Intent.ACTION_BATTERY_CHANGED);
        filter.addAction(Intent.ACTION_SCREEN_ON);
        registerReceiver(receiver, filter, Context.RECEIVER_NOT_EXPORTED);
        hub.attach(this);
    }

    @Override public void onListenerDisconnected() { stop(); }

    @Override public void onDestroy() {
        stop();
        super.onDestroy();
    }

    private void stop() {
        if (hub == null) return;
        unregisterReceiver(receiver);
        phonePlayer.close();
        hub.detach();
        hub = null;
    }

    /** Just connected: tell the Mac how things stand. Only the last minute's notifications are sent. */
    void sendEverything() {
        if (hub == null) return;
        sendBattery();
        phonePlayer.send();
        hub.send(Hub.message("ringing", "on", hub.ringer.isRinging()));
        for (Waiting item : waiting.values()) {
            if (SystemClock.elapsedRealtime() - item.since < 60_000) hub.send(item.message);
        }
        waiting.clear();
    }

    /** The Mac went away without a goodbye, so send the last few seconds again once it's back. */
    void linkLost() {
        dropOld();
        justSent.forEach(waiting::putIfAbsent);
        justSent.clear();
    }

    private void dropOld() { justSent.values().removeIf(item -> SystemClock.elapsedRealtime() - item.since > 10_000); }

    // Battery

    private void readBattery(Intent intent) {
        int newLevel = intent.getIntExtra(BatteryManager.EXTRA_LEVEL, 0) * 100
                / Math.max(1, intent.getIntExtra(BatteryManager.EXTRA_SCALE, 100));
        boolean newCharging = intent.getIntExtra(BatteryManager.EXTRA_PLUGGED, 0) != 0;
        if (newLevel == level && newCharging == charging) return;
        level = newLevel;
        charging = newCharging;
        sendBattery();
    }

    private void sendBattery() {
        if (level >= 0) hub.send(Hub.message("battery", "level", level, "charging", charging));
    }

    // Notifications

    @Override public void onNotificationPosted(StatusBarNotification sbn, RankingMap ranking) {
        if (hub == null || sbn.getPackageName().equals(getPackageName())) return;
        Notification n = sbn.getNotification();
        boolean incomingCall = calls.isRinging(sbn);
        if (incomingCall) ringing.add(sbn.getKey());
        else if (ringing.contains(sbn.getKey())) gone(sbn.getKey()); // answered, so take it off the Mac
        if (!incomingCall) {
            int skipped = Notification.FLAG_GROUP_SUMMARY | Notification.FLAG_ONGOING_EVENT
                    | Notification.FLAG_FOREGROUND_SERVICE;
            if ((n.flags & skipped) != 0 || (n.category != null && SKIP.contains(n.category))) return;
        }
        Ranking rank = new Ranking();
        boolean ranked = ranking.getRanking(sbn.getKey(), rank);
        // Leave out whatever the phone itself keeps silent.
        if (!incomingCall && ranked && rank.getImportance() < android.app.NotificationManager.IMPORTANCE_DEFAULT) return;

        Bundle extras = n.extras;
        if (isOwnMessage(extras)) return;
        String title = text(extras, Notification.EXTRA_TITLE);
        String body = text(extras, Notification.EXTRA_TEXT);
        if (body.isEmpty()) body = text(extras, Notification.EXTRA_BIG_TEXT);
        if (title.isEmpty() && body.isEmpty()) return;

        String before = shown.put(sbn.getKey(), title + "\n" + body);
        if ((title + "\n" + body).equals(before)) return;
        boolean silent = (before != null && !incomingCall && (n.flags & Notification.FLAG_ONLY_ALERT_ONCE) != 0)
                || (ranked && !rank.matchesInterruptionFilter()); // Do Not Disturb

        String app = calls.app(sbn);
        JSONObject message = Hub.message("notif",
                "key", sbn.getKey(), "app", appName(app), "title", title, "text", body,
                "icon", appIcon(app), "photo", photo(n),
                "canReply", replyAction(n) != null, "silent", silent,
                "canAnswer", incomingCall && calls.can(true, sbn), "canDecline", incomingCall && calls.can(false, sbn));
        dropOld();
        Waiting item = new Waiting(message, SystemClock.elapsedRealtime());
        if (hub.send(message)) {
            justSent.put(sbn.getKey(), item);
        } else {
            waiting.put(sbn.getKey(), item);
            hub.nudge();
        }
    }

    @Override public void onNotificationRemoved(StatusBarNotification sbn) { gone(sbn.getKey()); }

    private void gone(String key) {
        waiting.remove(key);
        justSent.remove(key);
        ringing.remove(key);
        if (hub != null && shown.remove(key) != null) hub.send(Hub.message("notif_gone", "key", key));
    }

    void dismiss(String key) { cancelNotification(key); }

    private StatusBarNotification find(String key) {
        StatusBarNotification[] active = getActiveNotifications(new String[] {key});
        return active == null || active.length == 0 ? null : active[0];
    }

    void call(String key, boolean answer) {
        StatusBarNotification call = find(key);
        if (call == null || !calls.perform(answer, call)) hub.send(Hub.message("call_failed", "key", key));
    }

    void reply(String key, String text) {
        StatusBarNotification sbn = find(key);
        Notification.Action action = sbn == null ? null : replyAction(sbn.getNotification());
        if (action == null) {
            hub.toast("Couldn't send your reply. The notification is gone.");
            return;
        }
        Bundle results = new Bundle();
        for (RemoteInput input : action.getRemoteInputs()) {
            if (input.getAllowFreeFormInput()) results.putCharSequence(input.getResultKey(), text);
        }
        Intent intent = new Intent();
        RemoteInput.addResultsToIntent(action.getRemoteInputs(), intent, results);
        try {
            action.actionIntent.send(this, 0, intent);
        } catch (PendingIntent.CanceledException e) {
            hub.toast("Couldn't send your reply");
        }
    }

    private static Notification.Action replyAction(Notification n) {
        Notification.Action found = replyAction(n.actions == null ? List.of() : List.of(n.actions));
        return found != null ? found : replyAction(new Notification.WearableExtender(n).getActions());
    }

    private static Notification.Action replyAction(List<Notification.Action> actions) {
        for (Notification.Action action : actions) {
            if (action.getRemoteInputs() == null || action.actionIntent == null) continue;
            for (RemoteInput input : action.getRemoteInputs()) {
                if (input.getAllowFreeFormInput()) return action;
            }
        }
        return null;
    }

    /** After a reply, chat apps post the notification again with your own words last. */
    private static boolean isOwnMessage(Bundle extras) {
        Parcelable[] bundles = extras.getParcelableArray(Notification.EXTRA_MESSAGES, Parcelable.class);
        if (bundles == null) return false;
        List<Notification.MessagingStyle.Message> messages =
                Notification.MessagingStyle.Message.getMessagesFromBundleArray(bundles);
        return !messages.isEmpty() && messages.get(messages.size() - 1).getSenderPerson() == null;
    }

    private static String text(Bundle extras, String key) {
        CharSequence value = extras.getCharSequence(key);
        return value == null ? "" : value.toString().trim();
    }

    String appName(String pkg) {
        PackageManager pm = getPackageManager();
        try {
            return pm.getApplicationLabel(pm.getApplicationInfo(pkg, 0)).toString();
        } catch (PackageManager.NameNotFoundException e) {
            return pkg;
        }
    }

    private String appIcon(String pkg) {
        try {
            return Hub.encode(getPackageManager().getApplicationIcon(pkg), 128, Bitmap.CompressFormat.PNG);
        } catch (PackageManager.NameNotFoundException e) {
            return "";
        }
    }

    /** The sender's photo, where the app gives one. */
    private String photo(Notification n) {
        Icon icon = n.getLargeIcon();
        Person caller = n.extras.getParcelable(Notification.EXTRA_CALL_PERSON, Person.class);
        if (icon == null && caller != null) icon = caller.getIcon();
        Drawable drawable = icon == null ? null : icon.loadDrawable(this);
        return drawable == null ? "" : Hub.encode(drawable, 128, Bitmap.CompressFormat.PNG);
    }
}
