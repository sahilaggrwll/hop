package dev.hop;

import android.app.Activity;
import android.content.ClipData;
import android.content.ClipboardManager;
import android.content.Context;
import android.content.Intent;
import android.os.Bundle;

/** Has no screen of its own. Sends the shared, selected or copied text to the Mac and closes. */
public final class SendActivity extends Activity {
    static final String CLIPBOARD = "dev.hop.CLIPBOARD";

    @Override protected void onCreate(Bundle state) {
        super.onCreate(state);
        String action = getIntent().getAction();
        if (CLIPBOARD.equals(action)) return; // must wait for focus
        Hub.get(this).sendText(getIntent().getCharSequenceExtra(
                Intent.ACTION_PROCESS_TEXT.equals(action) ? Intent.EXTRA_PROCESS_TEXT : Intent.EXTRA_TEXT));
        finish();
    }

    @Override public void onWindowFocusChanged(boolean focused) {
        if (!focused || isFinishing()) return;
        Hub.get(this).sendText(clipboardText(this));
        finish();
    }

    static CharSequence clipboardText(Context context) {
        ClipData clip = context.getSystemService(ClipboardManager.class).getPrimaryClip();
        return clip == null || clip.getItemCount() == 0 ? null : clip.getItemAt(0).coerceToText(context);
    }
}
