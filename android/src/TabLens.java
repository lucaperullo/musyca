package io.github.lucaperullo.musyca;

import android.animation.ValueAnimator;
import android.graphics.*;
import android.view.*;
import android.view.animation.Interpolator;
import android.widget.*;

// Motion and geometry from the local iOS 27 component measurements.
// All motion is a function of elapsed time. Sampling at 60/90/120 Hz gives the same trajectory.
final class TabLens extends LinearLayout {
    final Main a;
    final Paint paint=new Paint(Paint.ANTI_ALIAS_FLAG);
    final RectF rect=new RectF();
    float center,lift,down,downY;
    boolean cancelled;
    // 27.2.1, measured on a 1179 px wide display. These are fractions of the
    // display width, not dp, so different Android display zoom settings work.
    float halfWidth(){
        float rest=cell()*.5f;
        float screen=getRootView().getWidth();
        float held=Math.min(rest*1.40f,Math.max(rest+a.dp(5),screen*170.5f/1179f));
        return rest+(held-rest)*lift;
    }
    float halfHeight(){
        float rest=getHeight()*.5f-a.dp(4);
        return rest+(getHeight()*.573f-rest)*lift;
    }
    int preview;
    boolean drag;
    long pressedAt;
    ValueAnimator travel,raise;
    static Interpolator spring(double omega,double damping,double seconds){
        return u->{
            if(u>=1)return 1;
            double x=omega*seconds*u;
            if(damping>=1)return (float)(1-(1+x)*Math.exp(-x));
            double f=Math.sqrt(1-damping*damping);
            return (float)(1-Math.exp(-x*damping)*(Math.cos(x*f)+damping/f*Math.sin(x*f)));
        };
    }
    TabLens(Main parent){
        super(parent);a=parent;setGravity(Gravity.CENTER_VERTICAL);
        setPointerIcon(PointerIcon.getSystemIcon(a,PointerIcon.TYPE_HAND));
        a.pad(this,4,0);setClipChildren(false);setClipToPadding(false);setWillNotDraw(false);
        preview=a.tab;center=a.lensCenter<0?a.tab:a.lensCenter;lift=a.lensLift;
        for(int i=0;i<4;i++){
            int n=i;
            LinearLayout b=a.add(this,a.box(false),0,-1);b.setGravity(Gravity.CENTER);
            b.setContentDescription(a.tabs[i]);b.setOnClickListener(v->a.showTab(n));
            a.add(b,a.icon(a.icons[i],UI.WHITE,1),26,26);a.gap(b,2);
            a.add(b,a.label(a.tabs[i],10.5f,UI.WHITE),-1,15);
        }
        highlight(preview);
        if(center!=preview)move(preview);
        if(lift>0){
            if(lift<.95f)lift(true);
            postDelayed(settle,Math.max(40,200-(android.os.SystemClock.uptimeMillis()-a.pressedTabAt)));
        }
    }
    void highlight(int n){
        preview=n;
        for(int i=0;i<4;i++){
            LinearLayout tab=(LinearLayout)getChildAt(i);tab.setSelected(i==n);
            int colour=i==n?UI.PINK:UI.WHITE;
            ((ImageView)tab.getChildAt(0)).setColorFilter(colour);
            ((TextView)tab.getChildAt(2)).setTextColor(colour);
        }
    }
    void move(int n){
        if(travel!=null)travel.cancel();
        travel=ValueAnimator.ofFloat(center,n);travel.setDuration(335);
        travel.setInterpolator(spring(21,1,.335));travel.addUpdateListener(v->{center=(float)v.getAnimatedValue();invalidate();a.shell.invalidate();});travel.start();
    }
    final Runnable settle=()->lift(false);
    void lift(boolean up){
        if(raise!=null)raise.cancel();removeCallbacks(settle);
        raise=ValueAnimator.ofFloat(lift,up?1:0);raise.setDuration(up?270:140);
        raise.setInterpolator(up?spring(39,.55,.27):spring(55,1,.14));
        raise.addUpdateListener(v->{lift=(float)v.getAnimatedValue();invalidate();a.shell.invalidate();});raise.start();
    }
    float cell(){return (getWidth()-a.dp(8))/4f;}
    protected void onDraw(Canvas c){
        float cw=cell(),x=a.dp(4)+cw*(center+.5f),y=getHeight()/2f;
        float halfW=halfWidth(),halfH=halfHeight();
        rect.set(x-halfW,y-halfH,x+halfW,y+halfH);
        float opacity=Optics.available?Math.max(0,1-lift):1;
        paint.setColor(Color.argb((int)(117*opacity),0,0,0));
        c.drawRoundRect(rect,halfH*1.06f,halfH,paint);
        a.lensCenter=center;a.lensLift=lift;
    }
    @Override public boolean dispatchHoverEvent(MotionEvent e){
        if(!e.isFromSource(android.view.InputDevice.SOURCE_MOUSE)&&!e.isFromSource(android.view.InputDevice.SOURCE_STYLUS))
            return super.dispatchHoverEvent(e);
        int n=Math.min(3,Math.max(0,(int)((e.getX()-getPaddingLeft())/cell())));
        if(e.getActionMasked()==MotionEvent.ACTION_HOVER_EXIT){
            move(a.tab);lift(false);highlight(a.tab);
        }else if(e.getActionMasked()==MotionEvent.ACTION_HOVER_ENTER||n!=preview){
            highlight(n);move(n);lift(true);
        }
        return true;
    }
    public boolean onInterceptTouchEvent(MotionEvent e){return true;}
    public boolean onTouchEvent(MotionEvent e){
        float pos=Math.max(0,Math.min(3,(e.getX()-a.dp(4))/cell()-.5f));int n=Math.round(pos);
        switch(e.getActionMasked()){
            case 0:
                down=e.getX();downY=e.getY();drag=false;cancelled=false;a.pressedTabAt=e.getEventTime();if(a.scroll!=null)a.scroll.setLayerType(LAYER_TYPE_HARDWARE,null);pressedAt=e.getEventTime();lift(true);move(n);highlight(n);
                getParent().requestDisallowInterceptTouchEvent(true);break;
            case 2:
                if(cancelled)return true;
                float dx=Math.abs(e.getX()-down),dy=Math.abs(e.getY()-downY);
                if(!drag&&dy>=a.dp(6)&&dy>dx){
                    cancelled=true;highlight(a.tab);move(a.tab);lift(false);return true;
                }
                if(dx>a.dp(6))drag=true;
                if(drag){
                    if(travel!=null)travel.cancel();center=pos;
                    if(n!=preview){performHapticFeedback(HapticFeedbackConstants.CLOCK_TICK);highlight(n);}
                    invalidate();a.shell.invalidate();
                }break;
            case 1:
                if(a.scroll!=null)a.scroll.setLayerType(LAYER_TYPE_NONE,null);
                if(cancelled||e.getY() < -a.dp(24)||e.getY()>getHeight()+a.dp(24)){
                    highlight(a.tab);move(a.tab);lift(false);return true;
                }
                a.lensCenter=center;a.lensLift=Math.max(lift,.5f);
                if(n!=a.tab||a.detail!=null){a.showTab(n);}
                else{move(n);postDelayed(settle,Math.max(0,200-e.getEventTime()+pressedAt));if(!drag){if(a.feed!=null)a.feed.setSelection(0);else if(a.scroll!=null)a.scroll.smoothScrollTo(0,0);}}
                break;
            case 3:if(a.scroll!=null)a.scroll.setLayerType(LAYER_TYPE_NONE,null);highlight(a.tab);move(a.tab);lift(false);break;
        }
        return true;
    }
    protected void onDetachedFromWindow(){removeCallbacks(settle);if(raise!=null)raise.cancel();if(travel!=null)travel.cancel();super.onDetachedFromWindow();}
}
