package io.github.lucaperullo.musyca;

import android.animation.ValueAnimator;
import android.graphics.*;
import android.graphics.drawable.Drawable;
import android.os.*;
import android.view.*;
import android.view.accessibility.AccessibilityNodeInfo;

/** The singer's volume: a tap turns it down, and up and down it can be drawn to where one likes it. */
final class SingerSlider extends View {
    static final int KNOB=48;
    private final Main a;
    private final Paint paint=new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Path pill=new Path();
    private final Drawable icon;
    private final Runnable moved;
    private float open,downY,from;
    private boolean drawn,wasOn,end;
    private ValueAnimator spring;
    private final Runnable watch=new Runnable(){public void run(){
        Singer.sync(a);
        if(wasOn!=Singer.on)opened();
        invalidate();postDelayed(this,300);
    }};

    /** `moved`: it opened or closed, and the lyrics beside it make room */
    SingerSlider(Main a,Runnable moved){
        super(a);this.a=a;this.moved=moved;
        icon=a.getDrawable(R.drawable.ic_mic_vocal).mutate();
        Singer.sync(a);wasOn=Singer.on;open=wasOn?1:0;a.scrollRate(this);
        setFocusable(true);setContentDescription("Singer’s volume");
    }
    protected void onAttachedToWindow(){super.onAttachedToWindow();watch.run();}
    protected void onDetachedFromWindow(){removeCallbacks(watch);super.onDetachedFromWindow();}

    private void opened(){
        wasOn=Singer.on;
        if(spring!=null)spring.cancel();
        spring=ValueAnimator.ofFloat(open,wasOn?1:0);spring.setDuration(ValueAnimator.areAnimatorsEnabled()?340:0);
        spring.setInterpolator(TabLens.spring(25,1,.29));
        spring.addUpdateListener(v->{open=Math.max(0,(float)v.getAnimatedValue());invalidate();});spring.start();
        moved.run();
    }
    private void set(boolean on,float level){
        Singer.set(a,on,level);
        boolean edge=on&&(Singer.level<=0||Singer.level>=1);
        if(on!=wasOn||edge&&!end)performHapticFeedback(Build.VERSION.SDK_INT>=30?HapticFeedbackConstants.CONFIRM:HapticFeedbackConstants.VIRTUAL_KEY);
        end=edge;
        if(on!=wasOn)opened();
        if(Build.VERSION.SDK_INT>=30)setStateDescription(on?Math.round(Singer.level*100)+" percent":"Full");
        invalidate();
    }
    protected void onDraw(Canvas c){
        float w=getWidth(),knob=w,full=getHeight(),h=Math.min(full*1.03f,knob+(full-knob)*open),top=Math.max(0,full-h);
        pill.reset();pill.addRoundRect(0,top,w,full,w/2,w/2,Path.Direction.CW);
        c.save();c.clipPath(pill);
        c.drawColor(Singer.on?0x29ffffff:0x1fffffff);
        if(Singer.on){
            paint.setStyle(Paint.Style.FILL);paint.setColor(0xebffffff);
            c.drawRect(0,full-knob-(full-top-knob)*Singer.level,w,full,paint);
        }
        c.restore();
        paint.setStyle(Paint.Style.STROKE);paint.setStrokeWidth(a.dp(.7f));paint.setColor(0x24ffffff);c.drawPath(pill,paint);
        boolean looking=Singer.looking();
        int size=a.dp(21),x=(int)(w-size)/2,y=(int)(full-knob/2-size/2f);
        icon.setBounds(x,y,x+size,y+size);icon.setTint(Singer.on?0xff151518:UI.WHITE);
        icon.setAlpha(looking?(int)(150+90*Math.sin(SystemClock.uptimeMillis()/230.)):Singer.on?215:255);
        icon.draw(c);
        if(looking)postInvalidateOnAnimation();
    }
    public boolean onTouchEvent(MotionEvent e){
        float knob=getWidth(),y=e.getY();
        switch(e.getActionMasked()){
            case MotionEvent.ACTION_DOWN:
                if(!Singer.on&&y<getHeight()-knob)return false;
                downY=y;from=Singer.level;drawn=false;getParent().requestDisallowInterceptTouchEvent(true);return true;
            case MotionEvent.ACTION_MOVE:
                if(Singer.on&&(drawn||Math.abs(y-downY)>a.dp(5))){drawn=true;set(true,from+(downY-y)/(getHeight()-knob));}
                return true;
            case MotionEvent.ACTION_UP:
                if(!drawn&&Math.abs(y-downY)<a.dp(9))performClick();
        }
        return true;
    }
    public boolean performClick(){super.performClick();set(!Singer.on,Singer.level);return true;}
    public void onInitializeAccessibilityNodeInfo(AccessibilityNodeInfo n){
        super.onInitializeAccessibilityNodeInfo(n);
        n.setClassName("android.widget.SeekBar");n.setClickable(true);
        n.setRangeInfo(new AccessibilityNodeInfo.RangeInfo(AccessibilityNodeInfo.RangeInfo.RANGE_TYPE_PERCENT,0,100,Singer.heard()*100));
        n.addAction(AccessibilityNodeInfo.AccessibilityAction.ACTION_SCROLL_FORWARD);n.addAction(AccessibilityNodeInfo.AccessibilityAction.ACTION_SCROLL_BACKWARD);
    }
    public boolean performAccessibilityAction(int action,Bundle args){
        if(action==AccessibilityNodeInfo.ACTION_SCROLL_FORWARD||action==AccessibilityNodeInfo.ACTION_SCROLL_BACKWARD){
            set(true,Singer.heard()+(action==AccessibilityNodeInfo.ACTION_SCROLL_FORWARD?.1f:-.1f));return true;
        }
        return super.performAccessibilityAction(action,args);
    }
}
