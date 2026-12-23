package io.github.lucaperullo.musyca;

import android.animation.ValueAnimator;
import android.graphics.*;
import android.view.*;
import android.widget.SeekBar;

// Keep the platform's accessibility and volume/seek gestures; replace its visual layer.
final class GlassSlider extends SeekBar {
    final Paint paint=new Paint(Paint.ANTI_ALIAS_FLAG);
    final RenderNode rail=new RenderNode("Speaker slider");
    final Optics.Lens lens;
    final float density;
    float lift;
    boolean immersive;
    ValueAnimator spring;
    GlassSlider(Main a,boolean volume){
        super(a);density=getResources().getDisplayMetrics().density;
        setBackground(null);setThumb(null);setProgressDrawable(null);
        setPadding(a.dp(19),0,a.dp(19),0);
        setContentDescription(volume?"Speaker volume":"Playback position");
        lens=Optics.available?new Optics.Lens(density,false):null;
        a.scrollRate(this);
    }
    void press(boolean held){
        if(spring!=null)spring.cancel();
        spring=ValueAnimator.ofFloat(lift,held?1:0);
        spring.setInterpolator(held?TabLens.spring(39,.55,.27):TabLens.spring(55,1,.14));
        spring.setDuration(held?270:140);
        spring.addUpdateListener(v->{lift=(float)v.getAnimatedValue();invalidate();});spring.start();
    }
    public boolean onTouchEvent(MotionEvent e){
        switch(e.getActionMasked()){
            case MotionEvent.ACTION_DOWN:press(true);break;
            case MotionEvent.ACTION_CANCEL:case MotionEvent.ACTION_UP:press(false);break;
        }
        boolean result=super.onTouchEvent(e);
        if(immersive && getContext() instanceof Main a){
            int action=e.getActionMasked();
            if(action==MotionEvent.ACTION_UP||action==MotionEvent.ACTION_CANCEL)a.root.up(this);
            else {
                float fraction=getProgress()/(float)Math.max(1,getMax());
                a.root.scrub(this,getPaddingLeft()+fraction*(getWidth()-getPaddingLeft()-getPaddingRight()),
                    getHeight()*.5f,action==MotionEvent.ACTION_DOWN);
            }
        }
        return result;
    }
    protected synchronized void onDraw(Canvas c){
        float w=getWidth(),y=getHeight()*.5f,d=density;
        float start=getPaddingLeft(),end=w-getPaddingRight();
        float x=start+(end-start)*(getProgress()/(float)Math.max(1,getMax()));
        boolean held=lift>.006f&&lens!=null&&c.isHardwareAccelerated();
        Canvas layer=c;
        if(held&&!immersive){rail.setPosition(0,0,getWidth(),getHeight());layer=rail.beginRecording();layer.drawColor(0xff2b2b2e);}
        paint.setColor(immersive?0x48ffffff:0xff454548);layer.drawRoundRect(0,y-3*d,w,y+3*d,3*d,3*d,paint);
        paint.setColor(immersive?UI.WHITE:UI.PINK);layer.drawRoundRect(0,y-3*d,x,y+3*d,3*d,3*d,paint);
        if(held&&!immersive){
            rail.endRecording();c.drawRenderNode(rail);
            lens.draw(c,rail,null,x,y,(18.5f+10.85f*lift)*d,(12+7.2f*lift)*d,lift);
        }
        if(!held||lift<1){
            float amount=held?Math.max(0,1-lift):1;
            paint.setColor(Color.argb((int)(50*amount),0,0,0));
            c.drawRoundRect(x-18.5f*d,y-10*d,x+18.5f*d,y+14*d,12*d,12*d,paint);
            paint.setColor(Color.argb((int)(255*amount),252,252,252));
            c.drawRoundRect(x-18.5f*d,y-12*d,x+18.5f*d,y+12*d,12*d,12*d,paint);
        }
    }
}
