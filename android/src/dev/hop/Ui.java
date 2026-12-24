package dev.hop;

import android.app.Activity;
import android.content.res.ColorStateList;
import android.graphics.Bitmap;
import android.graphics.Color;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.graphics.drawable.RippleDrawable;
import android.text.TextUtils;
import android.util.TypedValue;
import android.view.Gravity;
import android.view.HapticFeedbackConstants;
import android.view.View;
import android.view.ViewGroup.LayoutParams;
import android.widget.FrameLayout;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.TextView;

/** The few One UI pieces the app is made of: a large title, rounded cards, and rows inside them. */
final class Ui {
    static final int BLUE = 0xFF387AFF, GREEN = 0xFF14A866, ORANGE = 0xFFEF5E16, PURPLE = 0xFF7A5CF0;

    final int accent, text, soft, card, fill, line, red;
    private final Activity activity;

    Ui(Activity activity) {
        this.activity = activity;
        TypedValue value = new TypedValue();
        activity.getTheme().resolveAttribute(android.R.attr.colorAccent, value, true);
        accent = value.resourceId != 0 ? activity.getColor(value.resourceId) : value.data;
        text = activity.getColor(R.color.text);
        soft = activity.getColor(R.color.text_soft);
        card = activity.getColor(R.color.card);
        fill = activity.getColor(R.color.fill);
        line = activity.getColor(R.color.line);
        red = activity.getColor(R.color.red);
    }

    int dp(float value) { return Math.round(value * activity.getResources().getDisplayMetrics().density); }

    LinearLayout column(LinearLayout parent) {
        LinearLayout column = new LinearLayout(activity);
        column.setOrientation(LinearLayout.VERTICAL);
        if (parent != null) parent.addView(column, new LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT));
        return column;
    }

    /** Samsung's own typeface where there is one, otherwise the phone's normal one. */
    TextView label(String value, float size, int color, int weight) {
        TextView view = new TextView(activity);
        view.setText(value);
        view.setTextSize(size);
        view.setTextColor(color);
        view.setTypeface(Typeface.create(Typeface.create("sec", Typeface.NORMAL), weight, false));
        return view;
    }

    void header(LinearLayout page, String title, String subtitle) {
        LinearLayout header = column(page);
        header.setGravity(Gravity.CENTER);
        header.setPadding(dp(24), dp(72), dp(24), dp(56));
        TextView big = label(title, 34, text, 400);
        big.setGravity(Gravity.CENTER);
        big.setAccessibilityHeading(true);
        header.addView(big);
        TextView small = label(subtitle, 15, soft, 400);
        small.setGravity(Gravity.CENTER);
        small.setPadding(0, dp(6), 0, 0);
        header.addView(small);
    }

    void section(LinearLayout page, String title) {
        TextView view = label(title, 14, soft, 600);
        view.setPadding(dp(24), dp(16), dp(24), dp(8));
        view.setAccessibilityHeading(true);
        page.addView(view);
    }

    void note(LinearLayout page, String value) {
        TextView view = label(value, 13, soft, 400);
        view.setPadding(dp(24), dp(4), dp(24), dp(12));
        page.addView(view);
    }

    LinearLayout card(LinearLayout page) {
        LinearLayout card = column(null);
        card.setBackground(shape(this.card, 26));
        card.setClipToOutline(true); // keeps the press effect inside the corners
        LinearLayout.LayoutParams params = new LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT);
        params.bottomMargin = dp(12);
        page.addView(card, params);
        return card;
    }

    /** One line of a card. Give it an action to make it tappable, or a button for the right-hand side. */
    LinearLayout row(LinearLayout card, int icon, int color, String title, String detail, Runnable action) {
        if (card.getChildCount() > 0) {
            View divider = new View(activity);
            divider.setBackgroundColor(line);
            LinearLayout.LayoutParams params = new LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, Math.max(1, dp(0.7f)));
            params.setMarginStart(dp(icon == 0 ? 24 : 76));
            params.setMarginEnd(dp(24));
            card.addView(divider, params);
        }
        LinearLayout row = new LinearLayout(activity);
        row.setGravity(Gravity.CENTER_VERTICAL);
        row.setMinimumHeight(dp(64));
        row.setPadding(dp(24), dp(14), dp(20), dp(14));
        card.addView(row, new LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT));
        if (icon != 0) {
            LinearLayout.LayoutParams params = new LinearLayout.LayoutParams(dp(36), dp(36));
            params.setMarginEnd(dp(16));
            row.addView(badge(icon, color, 36, 13), params);
        }
        LinearLayout words = column(null);
        words.addView(label(title, 17, icon == 0 && color != 0 ? color : text, 400));
        if (detail != null) {
            TextView small = label(detail, 13, soft, 400);
            small.setPadding(0, dp(2), 0, 0);
            words.addView(small);
        }
        row.addView(words, new LinearLayout.LayoutParams(0, LayoutParams.WRAP_CONTENT, 1));
        if (action != null) press(row, new GradientDrawable(), action);
        return row;
    }

    /** A white symbol on a coloured, rounded square, as in Samsung's Settings. */
    ImageView badge(int icon, int color, int size, int radius) {
        ImageView view = new ImageView(activity);
        view.setImageResource(icon);
        int inset = dp(size * 0.21f);
        view.setPadding(inset, inset, inset, inset);
        view.setBackground(shape(color, radius));
        return view;
    }

    ImageView picture(Bitmap bitmap, int radius) {
        ImageView view = new ImageView(activity);
        view.setImageBitmap(bitmap);
        view.setScaleType(ImageView.ScaleType.CENTER_CROP);
        view.setBackground(shape(fill, radius));
        view.setClipToOutline(true);
        return view;
    }

    void pill(LinearLayout row, String title, Runnable action) {
        TextView view = label(title, 14, accent, 600);
        view.setGravity(Gravity.CENTER);
        view.setPadding(dp(16), 0, dp(16), 0);
        press(view, shape(fill, 18), action);
        LinearLayout.LayoutParams params = new LinearLayout.LayoutParams(LayoutParams.WRAP_CONTENT, dp(36));
        params.setMarginStart(dp(12));
        row.addView(view, params);
    }

    /** A round symbol button. Filled ones use the accent colour. */
    void round(LinearLayout row, int icon, String name, int size, boolean filled, Runnable action) {
        ImageView view = new ImageView(activity);
        view.setImageResource(icon);
        view.setContentDescription(name);
        boolean dark = Color.luminance(accent) < 0.45f;
        view.setImageTintList(ColorStateList.valueOf(filled ? (dark ? Color.WHITE : Color.BLACK) : text));
        int inset = dp(size * (filled ? 0.27f : 0.23f));
        view.setPadding(inset, inset, inset, inset);
        press(view, shape(filled ? accent : Color.TRANSPARENT, size / 2f), action);
        FrameLayout cell = new FrameLayout(activity);
        cell.addView(view, new FrameLayout.LayoutParams(dp(size), dp(size), Gravity.CENTER));
        row.addView(cell, new LinearLayout.LayoutParams(0, dp(68), 1));
    }

    /** One line that ends in … when it is too long. */
    TextView single(TextView view) {
        view.setSingleLine();
        view.setEllipsize(TextUtils.TruncateAt.END);
        return view;
    }

    private GradientDrawable shape(int color, float radius) {
        GradientDrawable shape = new GradientDrawable();
        shape.setColor(color);
        shape.setCornerRadius(dp(radius));
        return shape;
    }

    private void press(View view, GradientDrawable background, Runnable action) {
        GradientDrawable mask = shape(Color.WHITE, 0);
        mask.setCornerRadius(background.getCornerRadius());
        view.setBackground(new RippleDrawable(ColorStateList.valueOf(fill), background, mask));
        view.setOnClickListener(pressed -> {
            pressed.performHapticFeedback(HapticFeedbackConstants.CONTEXT_CLICK);
            action.run();
        });
    }
}
