package io.github.lucaperullo.musyca;

import android.animation.ValueAnimator;
import android.graphics.*;
import android.view.*;
import android.widget.FrameLayout;

// Lens for controls which move over the live player, rather than over the tab bar.
final class LiquidRoot extends FrameLayout {
    private final Main app;
    private final RenderNode frame=new RenderNode("Live player and controls");
    private final int[] location=new int[2];
    private Optics.Lens lens;
    private View target;
    private float strength,cx,cy,rx,ry;
    private boolean slider;
    private ValueAnimator animator;
    LiquidRoot(Main context){super(context);app=context;}

    void down(View button){
        if(!Optics.available||!button.isAttachedToWindow()||button.getRootView()!=getRootView())return;
        target=button;
        slider=false;
        animateLift(true);
    }
    void scrub(View bar,float x,float y,boolean start){
        if(!Optics.available)return;
        slider=true;target=bar;
        bar.getLocationInWindow(location);
        cx=location[0]+x;cy=location[1]+y;
        if(start)animateLift(true);
        invalidate();
    }
    void up(View v){if(v==target)animateLift(false);}
    private void animateLift(boolean active){
        if(animator!=null)animator.cancel();
        if(lens==null)lens=new Optics.Lens(getResources().getDisplayMetrics().density,false);
        animator=ValueAnimator.ofFloat(strength,active?1:0);
        animator.setDuration(slider?(active?270:140):(active?360:640));
        animator.setInterpolator(slider?(active?TabLens.spring(39,.55,.27):TabLens.spring(55,1,.14)):
                (active?TabLens.spring(26,.60,.36):TabLens.spring(15,.40,.64)));
        animator.addUpdateListener(v->{
            strength=(float)v.getAnimatedValue();
            if(!active&&strength<.006f)target=null;
            invalidate();
        });
        animator.start();
    }

    protected void dispatchDraw(Canvas canvas){
        if(target==null||strength<.006f||!target.isAttachedToWindow()||!canvas.isHardwareAccelerated()){
            super.dispatchDraw(canvas);return;
        }
        frame.setPosition(0,0,getWidth(),getHeight());
        Canvas layers=frame.beginRecording();
        super.dispatchDraw(layers);frame.endRecording();
        canvas.drawRenderNode(frame);
        float d=getResources().getDisplayMetrics().density;
        if(slider){
            rx=(18.5f+10.85f*strength)*d;ry=(12+7.2f*strength)*d;
        }else{
            target.getLocationInWindow(location);
            cx=location[0]+target.getWidth()*.5f*target.getScaleX();
            cy=location[1]+target.getHeight()*.5f*target.getScaleY();
            rx=target.getWidth()*.5f+8*d*strength;
            ry=target.getHeight()*.5f+4*d*strength;
        }
        lens.draw(canvas,frame,null,cx,cy,rx,ry,strength);
    }
}
