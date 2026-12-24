package dev.hop;

import android.Manifest;
import android.app.Notification;
import android.app.PendingIntent;
import android.content.Context;
import android.content.pm.PackageManager;
import android.service.notification.StatusBarNotification;
import android.telecom.TelecomManager;

/**
 * Answers and declines ringing calls for the Mac. The sound stays on the phone.
 *
 * With the Phone permission, Hop asks Android itself. Without it, and for calls in apps such as WhatsApp,
 * it presses the buttons on the call's notification. That mostly works only for declining, because
 * answering opens the app's screen and Android doesn't let Hop do that from the background.
 */
final class Calls {
    static final String PERMISSION = Manifest.permission.ANSWER_PHONE_CALLS;

    private final Context context;
    private final TelecomManager telecom;

    Calls(Context context) {
        this.context = context;
        telecom = context.getSystemService(TelecomManager.class);
    }

    static boolean isRinging(Notification n) {
        int type = n.extras.getInt(Notification.EXTRA_CALL_TYPE, Notification.CallStyle.CALL_TYPE_UNKNOWN);
        return type == Notification.CallStyle.CALL_TYPE_UNKNOWN
                ? Notification.CATEGORY_CALL.equals(n.category) && n.fullScreenIntent != null
                : type == Notification.CallStyle.CALL_TYPE_INCOMING;
    }

    boolean can(boolean answer, StatusBarNotification call) {
        return isPhoneCall(call) || button(answer, call) != null;
    }

    /** Returns false if it couldn't be done. */
    @SuppressWarnings("deprecation") // replaced only for apps that take over the whole phone screen
    boolean perform(boolean answer, StatusBarNotification call) {
        if (!isRinging(call.getNotification())) return false;
        PendingIntent button = button(answer, call);
        // Its own decline button is the safer choice, because endCall() can hang up another call.
        if (isPhoneCall(call) && (answer || button == null)) {
            if (!answer) return telecom.endCall();
            telecom.acceptRingingCall();
            return true;
        }
        if (button == null) return false;
        try {
            button.send();
            return true;
        } catch (PendingIntent.CanceledException e) {
            return false;
        }
    }

    /** A call on the phone's own number that Hop is allowed to handle, not one from an app such as WhatsApp. */
    private boolean isPhoneCall(StatusBarNotification call) {
        String app = call.getPackageName();
        return context.checkSelfPermission(PERMISSION) == PackageManager.PERMISSION_GRANTED
                && (app.equals(telecom.getDefaultDialerPackage()) || app.equals(telecom.getSystemDialerPackage())
                || app.equals("com.samsung.android.incallui"));
    }

    private static PendingIntent button(boolean answer, StatusBarNotification call) {
        PendingIntent button = call.getNotification().extras.getParcelable(
                answer ? Notification.EXTRA_ANSWER_INTENT : Notification.EXTRA_DECLINE_INTENT, PendingIntent.class);
        return button == null || button.isActivity() ? null : button;
    }
}
