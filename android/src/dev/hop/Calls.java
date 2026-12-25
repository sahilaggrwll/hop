package dev.hop;

import android.Manifest;
import android.app.Notification;
import android.app.PendingIntent;
import android.content.Context;
import android.content.pm.PackageManager;
import android.service.notification.StatusBarNotification;
import android.telecom.TelecomManager;
import android.telephony.TelephonyManager;
import java.util.Objects;

/**
 * Answers and declines ringing calls for the Mac. The sound stays on the phone.
 *
 * With the Phone permission, Hop asks Android itself. Without it, and for calls in apps such as WhatsApp,
 * it presses the buttons on the call's notification. That mostly works only for declining, because
 * answering opens the app's screen and Android doesn't let Hop do that from the background.
 */
final class Calls {
    /** Android asks for these together, as making and managing phone calls. */
    static final String[] PERMISSIONS = {
        Manifest.permission.ANSWER_PHONE_CALLS, Manifest.permission.READ_PHONE_STATE};
    /** Shows Samsung's calls. It isn't the Phone app itself, and has no icon on the home screen. */
    private static final String SAMSUNG = "com.samsung.android.incallui";

    private final Context context;
    private final TelecomManager telecom;
    private final TelephonyManager telephony;

    Calls(Context context) {
        this.context = context;
        telecom = context.getSystemService(TelecomManager.class);
        telephony = context.getSystemService(TelephonyManager.class);
    }

    static boolean allowed(Context context) {
        for (String permission : PERMISSIONS) if (!has(context, permission)) return false;
        return true;
    }

    private static boolean has(Context context, String permission) {
        return context.checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED;
    }

    @SuppressWarnings("deprecation") // the replacement looks at one SIM only
    boolean isRinging(StatusBarNotification call) {
        Notification n = call.getNotification();
        int type = n.extras.getInt(Notification.EXTRA_CALL_TYPE, Notification.CallStyle.CALL_TYPE_UNKNOWN);
        if (type == Notification.CallStyle.CALL_TYPE_INCOMING) return true;
        if (!Notification.CATEGORY_CALL.equals(n.category)) return false;
        // Samsung's notification says the call is already answered while it's still ringing, so ask Android.
        if (isPhoneApp(call.getPackageName()) && has(context, Manifest.permission.READ_PHONE_STATE)) {
            return telephony.getCallState() == TelephonyManager.CALL_STATE_RINGING;
        }
        return type == Notification.CallStyle.CALL_TYPE_UNKNOWN && n.fullScreenIntent != null;
    }

    /** The app whose name and icon stand for this call. */
    String app(StatusBarNotification call) {
        String app = call.getPackageName();
        return app.equals(SAMSUNG) ? Objects.requireNonNullElse(telecom.getSystemDialerPackage(), app) : app;
    }

    boolean can(boolean answer, StatusBarNotification call) {
        return isPhoneCall(call) || button(answer, call) != null;
    }

    /** Returns false if it couldn't be done. */
    @SuppressWarnings("deprecation") // replaced only for apps that take over the whole phone screen
    boolean perform(boolean answer, StatusBarNotification call) {
        if (!isRinging(call)) return false;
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
        return has(context, Manifest.permission.ANSWER_PHONE_CALLS) && isPhoneApp(call.getPackageName());
    }

    private boolean isPhoneApp(String app) {
        return app.equals(SAMSUNG) || app.equals(telecom.getDefaultDialerPackage())
                || app.equals(telecom.getSystemDialerPackage());
    }

    private static PendingIntent button(boolean answer, StatusBarNotification call) {
        PendingIntent button = call.getNotification().extras.getParcelable(
                answer ? Notification.EXTRA_ANSWER_INTENT : Notification.EXTRA_DECLINE_INTENT, PendingIntent.class);
        return button == null || button.isActivity() ? null : button;
    }
}
