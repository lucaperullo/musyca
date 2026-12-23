package io.github.lucaperullo.musyca;

import android.animation.ValueAnimator;
import android.app.Activity;
import android.content.SharedPreferences;
import android.graphics.*;
import android.media.*;
import android.view.*;

/**
 * The launch screen, the same score as App/Opening.swift. One groove draws the m, sways while the
 * app loads, then runs out until its last arch opens onto the app.
 */
final class Opening extends View {
    interface Ready { boolean check(); }

    private static final float PATIENCE = 2.5f;
    private static final float LAST_ARCH = 512 + 2 * MarkShape.turn;

    private final boolean first;
    private final float settled, rest, lead, exit;
    private final Ready ready;
    private final Runnable done;
    private final Paint ink = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint glow = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint clear = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Path path = new Path(), part = new Path();
    private final PathMeasure measure = new PathMeasure();
    private final Matrix place = new Matrix();
    private final float[] sway = new float[5];
    private final SoundPool sounds;
    private int arrival, departure, loaded;
    private long asked, heard;
    private float time, leave = -1;
    private long last;
    private boolean hurried, ended;
    private int calm;

    /** Covers the activity until the app is ready. Does nothing when animations are turned off. */
    static void show(Activity app, Ready ready) {
        if (!ValueAnimator.areAnimatorsEnabled()) { app.getWindow().setBackgroundDrawableResource(R.color.app); return; }
        SharedPreferences seen = app.getSharedPreferences("opening", 0);
        cover(app, !seen.getBoolean("seen", false), ready, () -> seen.edit().putBoolean("seen", true).apply());
    }

    /** The first launch once more, over the open app */
    static void replay(Activity app) { if (ValueAnimator.areAnimatorsEnabled()) cover(app, true, () -> true, () -> {}); }

    private static void cover(Activity app, boolean first, Ready ready, Runnable then) {
        Opening[] view = new Opening[1];
        view[0] = new Opening(app, first, ready, () -> {
            then.run();
            app.getWindow().setBackgroundDrawableResource(R.color.app);
            if (view[0].getParent() != null) ((ViewGroup) view[0].getParent()).removeView(view[0]);
        });
        app.addContentView(view[0], new ViewGroup.LayoutParams(-1, -1));
    }

    private Opening(Activity app, boolean first, Ready ready, Runnable done) {
        super(app);
        this.first = first; this.ready = ready; this.done = done;
        settled = first ? MarkShape.settledFirst : MarkShape.settled;
        rest = first ? MarkShape.restFirst : MarkShape.rest;
        lead = first ? MarkShape.lead : 0;
        exit = lead + MarkShape.leaveTime;
        ink.setStyle(Paint.Style.STROKE); ink.setStrokeCap(Paint.Cap.ROUND); ink.setStrokeJoin(Paint.Join.ROUND);
        clear.setBlendMode(BlendMode.CLEAR);
        setContentDescription("Musyca");
        // Follows silent mode and stays quiet over other music
        boolean loud = app.getSharedPreferences(Store.PREFS, 0).getBoolean("launchSound", true)
                && !app.getSystemService(AudioManager.class).isMusicActive();
        sounds = !loud ? null : new SoundPool.Builder().setMaxStreams(2).setAudioAttributes(new AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_ASSISTANCE_SONIFICATION).setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION).build()).build();
        if (sounds != null) {
            sounds.setOnLoadCompleteListener((pool, id, status) -> loaded++);
            arrival = sounds.load(app, first ? R.raw.arrivalfirst : R.raw.arrival, 1);
            departure = sounds.load(app, R.raw.departure, 1);
        }
        setOnClickListener(v -> hurried = true);
    }

    @Override protected void onDraw(Canvas canvas) {
        long now = System.nanoTime();
        if (last == 0) {
            // The first frame is the flat launch colour. Hold it for the sound, but not for long
            if (asked == 0) asked = now;
            if (sounds != null && loaded < 2 && now - asked < 600_000_000L) {
                canvas.drawColor(MarkShape.night[1]);
                postInvalidateOnAnimation();
                return;
            }
            play(arrival);
            last = now;
        }
        float gap = (now - last) / 1e9f, step = Math.min(gap, .1f);
        last = now;
        // The app is loading behind the logo. Leave once it stops holding up frames
        calm = gap < .034f ? calm + 1 : 0;
        // A slow frame pauses the animation. With sound it then catches up with what is heard
        float played = (now - heard) / 1e9f;
        if (leave >= 0) { leave += step; leave += catchUp(leave, played, gap); }
        float before = time;
        time += step;
        if (leave < 0) time += catchUp(time, played, gap);
        if (first && before < MarkShape.drawn && time >= MarkShape.drawn) performHapticFeedback(HapticFeedbackConstants.CONTEXT_CLICK);
        if (leave < 0 && time >= settled && (time >= rest || hurried)
                && (ready.check() && (calm >= 8 || time >= rest + 1) || time >= rest + PATIENCE)) {
            leave = 0;
            play(departure);
        }
        if (leave >= exit) {
            if (!ended) { ended = true; post(done); }
            return;
        }
        paint(canvas, time, leave);
        postInvalidateOnAnimation();
    }

    private void play(int sound) {
        heard = sounds != null && loaded == 2 && sounds.play(sound, 1, 1, 1, 0, 1) != 0 ? System.nanoTime() : 0;
    }

    /** Closes the distance to what is being heard within a tenth of a second */
    private float catchUp(float shown, float played, float gap) {
        return heard == 0 ? 0 : (played - shown) * Math.min(1, gap * 9);
    }

    @Override protected void onDetachedFromWindow() {
        super.onDetachedFromWindow();
        // The last bell rings on after the launch screen is gone
        if (sounds != null) new android.os.Handler(android.os.Looper.getMainLooper()).postDelayed(sounds::release, 3500);
    }

    private void paint(Canvas canvas, float t, float leaving) {
        float w = getWidth(), h = getHeight(), away = Math.max(0, leaving - lead);
        float opened = power((away - MarkShape.openFrom) / (MarkShape.leaveTime - MarkShape.openFrom), 2), dp = getResources().getDisplayMetrics().density;

        // Where the logo sits. The name makes it smaller and moves it left
        float word = MarkShape.wordRight - MarkShape.left, spring = MarkShape.crown + MarkShape.turn;
        float big = Math.min(Math.min(w * .55f, h * .46f), 300 * dp) / (MarkShape.right - MarkShape.left);
        float small = Math.min(Math.min(w * .78f, h * .9f), 480 * dp) / word;
        float gathered = first ? smooth((t - MarkShape.gather) / .62f) : 0, named = gathered * (1 - smooth(away / .42f));
        float scale = big + (small - big) * named;
        float focusX = 512 + (MarkShape.left + word / 2 - 512) * named, focusY = 512;
        if (leaving >= 0) {
            // Towards the last arch, then through it
            focusX += (LAST_ARCH - focusX) * smooth(away / .5f);
            focusY += (spring - focusY) * smooth(opened * 1.6f);
            float doorway = MarkShape.turn - MarkShape.pitch - MarkShape.line / 2;
            scale *= (float) Math.exp(Math.log(Math.hypot(w, h) / 2 / doorway * 1.12 / scale) * opened);
        }
        place.setTranslate(-focusX, -focusY);
        place.postScale(scale, scale);
        place.postTranslate(w / 2, h / 2);

        // Colour, with the doorway cut out of it
        float fall = 1700 * power((away - .2f) / .38f, 2.4f), far = MarkShape.foot + fall;
        // Once only the last arch is left, its near legs catch up with the far ones
        float bowl = MarkShape.foot - MarkShape.turn, near = bowl + (far - bowl) * smooth((away - MarkShape.runOut) / .14f);
        float door = smooth((away - .42f) / .13f);
        int layer = door > 0 ? canvas.saveLayer(0, 0, w, h, null) : canvas.save();
        field(canvas, w, h, t);
        if (door > 0) {
            arch((MarkShape.turn - MarkShape.pitch) * door, spring, near, near);
            path.close(); path.transform(place);
            canvas.drawPath(path, clear);
        }
        canvas.restoreToCount(layer);

        // The groove
        float span = MarkShape.right + (MarkShape.wordRight - MarkShape.right) * gathered * (1 - smooth(away / .3f));
        float[] ends = {MarkShape.left, MarkShape.top, span, MarkShape.base};
        place.mapPoints(ends);
        ink.setShader(new LinearGradient(ends[0], ends[1], ends[2], ends[3], MarkShape.glow, null, Shader.TileMode.CLAMP));
        ink.setStrokeWidth(MarkShape.line * scale);
        float gone = smooth(away / MarkShape.runOut);
        for (int i = 0; i < 5; i++) sway[i] = lift(i, t) * (1 - gone);
        for (int i = 0; i < 3; i++) {
            float shift = (1 - i) * MarkShape.pitch;
            if (gone < 1) {
                float tail = groove(shift, fall);
                trace(canvas, tail * gone, smooth((t - MarkShape.begin - i * .06f) / (MarkShape.drawn - MarkShape.begin + .1f)));
            } else {
                arch(MarkShape.turn + shift, spring, near, far);
                trace(canvas, 0, 1);
            }
        }
        if (first) word(canvas, t, Math.max(0, leaving));
    }

    /** Draws the part of the current path between two fractions of its length */
    private void trace(Canvas canvas, float from, float to) {
        if (to - from <= .001f) return;
        path.transform(place);
        measure.setPath(path, false);
        float length = measure.getLength();
        part.rewind();
        measure.getSegment(length * from, length * to, part, true);
        canvas.drawPath(part, ink);
    }

    /** One line of the m. Returns how much of it lies before the last arch */
    private float groove(float shift, float fall) {
        float turn = MarkShape.turn, x = 512 - 3 * turn, wide = turn + shift, tight = turn - shift;
        float one = MarkShape.crown + turn + sway[1], two = MarkShape.crown + turn + sway[3];
        float bowl = MarkShape.foot - turn + sway[2], near = MarkShape.foot + sway[0], far = MarkShape.foot + sway[4] + fall;
        path.rewind();
        path.moveTo(x - shift, near);
        path.lineTo(x - shift, one);
        turn(x + turn, one, wide, 180);
        path.lineTo(x + 2 * turn + shift, bowl);
        turn(x + 3 * turn, bowl, tight, -180);
        path.lineTo(x + 4 * turn - shift, two);
        turn(x + 5 * turn, two, wide, 180);
        path.lineTo(x + 6 * turn + shift, far);
        float before = near - one + (float) Math.PI * wide + bowl - one + (float) Math.PI * tight;
        float after = bowl - two + (float) Math.PI * wide + far - two;
        return before / (before + after);
    }

    /** The last arch on its own */
    private void arch(float radius, float spring, float near, float far) {
        path.rewind();
        path.moveTo(LAST_ARCH - radius, near);
        path.lineTo(LAST_ARCH - radius, spring);
        turn(LAST_ARCH, spring, radius, 180);
        path.lineTo(LAST_ARCH + radius, far);
    }

    private void turn(float x, float y, float radius, float sweep) {
        path.arcTo(x - radius, y - radius, x + radius, y + radius, 180, sweep, false);
    }

    /** Moves the five ends and turns of the groove, from the left, like one string */
    private float lift(int index, float t) {
        float since = t - MarkShape.drawn - index * .07f, waited = t - rest, y = 0;
        // Settles after it is drawn
        if (since > 0) y = -58 * (float) (Math.sin(Math.min(since * 6.2, 2 * Math.PI)) * Math.exp(-2.6 * since));
        // Keeps swaying while the app loads
        if (waited > 0) y -= 26 * smooth(waited / .6f) * (float) (1 - Math.cos(waited * 6.6 - index * .6));
        return index == 0 || index == 4 ? y : y * .65f;
    }

    private void word(Canvas canvas, float t, float away) {
        for (int i = 0; i < MarkShape.letters.length; i++) for (int n = 0; n < MarkShape.letters[i].length; n++) {
            float reach = smooth((t - MarkShape.write - i * MarkShape.letterStep - n * MarkShape.strokeStep) / MarkShape.letterTime);
            // Leaving plays it backwards, from the last letter
            float kept = 1 - smooth((away - (4 - i) * .02f) / .2f);
            if (reach * kept <= .001f) continue;
            float[][] stroke = MarkShape.letters[i][n];
            path.rewind();
            path.moveTo(stroke[0][0], stroke[0][1]);
            for (int k = 1; k < stroke.length; k++) {
                float[] p = stroke[k];
                if (p.length == 6) path.cubicTo(p[0], p[1], p[2], p[3], p[4], p[5]); else path.lineTo(p[0], p[1]);
            }
            trace(canvas, 0, reach * kept);
        }
    }

    /** Starts as the flat colour of the system launch screen */
    private void field(Canvas canvas, float w, float h, float t) {
        canvas.drawColor(MarkShape.night[1]);
        float reach = Math.max(w, h), drift = t * .8f;
        glow.setAlpha(Math.round(255 * smooth(t / .8f)));
        light(canvas, w, h, MarkShape.night[0], .08 + .1 * Math.sin(drift), .02 + .05 * Math.cos(drift), reach * .72f);
        light(canvas, w, h, MarkShape.night[2], .95 - .12 * Math.sin(drift * .8), 1 - .05 * Math.cos(drift), reach * .82f);
    }

    private void light(Canvas canvas, float w, float h, int tone, double x, double y, float reach) {
        glow.setShader(new RadialGradient((float) x * w, (float) y * h, reach, tone, tone & 0xffffff, Shader.TileMode.CLAMP));
        canvas.drawRect(0, 0, w, h, glow);
    }

    private static float clamp(float x) { return Math.min(Math.max(x, 0), 1); }
    private static float power(float x, float by) { return (float) Math.pow(clamp(x), by); }
    /** Starts and stops without a visible edge */
    private static float smooth(float x) { float v = clamp(x); return v * v * v * (v * (6 * v - 15) + 10); }
}
