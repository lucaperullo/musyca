package io.github.lucaperullo.musyca;

import android.graphics.*;
import android.graphics.drawable.*;
import android.os.*;
import android.view.*;
import android.widget.*;
import java.util.*;

/** Karaoke across the whole screen. Turning the phone is all it takes; the player has a button for it too. */
final class Stage extends FrameLayout {
    private final Main a;
    private final Playback p;
    private Song song;
    private Lyrics lyrics;
    private String note="";
    private boolean playing,loading,controls=true,can;
    private View middle,singer;
    private FrameLayout bar;
    private ImageView play;
    private View rail;
    private int w,h,left,right,below;
    private final Runnable hide=()->{controls=false;arrange(true);};

    Stage(Main a){
        super(a);this.a=a;p=a.player;
        setClickable(true);setKeepScreenOn(true);a.scrollRate(this);
        Singer.lyrics(true);Singer.stage(a,true);
        setOnApplyWindowInsetsListener((v,i)->{
            float d=getResources().getDisplayMetrics().density;
            DisplayCutout cut=i.getDisplayCutout();
            int l=cut==null?0:Math.round(cut.getSafeInsetLeft()/d),r=cut==null?0:Math.round(cut.getSafeInsetRight()/d);
            // As far from one edge as from the other, so that the words stay where they are when the phone is turned over
            int side=Math.max(26,Math.max(l,r)+10);
            if(side!=left){left=right=side;build();}
            return i;
        });
    }
    protected void onSizeChanged(int width,int height,int ow,int oh){
        float d=getResources().getDisplayMetrics().density;w=Math.round(width/d);h=Math.round(height/d);below=16;
        if(left==0)left=right=26;
        post(this::build);
    }
    protected void onAttachedToWindow(){super.onAttachedToWindow();requestApplyInsets();wake();}
    void closed(){removeCallbacks(hide);Singer.stage(a,false);Singer.lyrics(a.panel!=null&&a.panel.mode==1);}
    private boolean shown(){return controls||!p.playing;}
    private void wake(){removeCallbacks(hide);controls=true;arrange(true);postDelayed(hide,4000);}

    void update(){
        Singer.sync(a);
        if(!Objects.equals(song,p.song)||lyrics!=p.lyrics||!note.equals(p.lyricNote)||can!=Singer.can(a)){build();return;}
        if(playing!=p.playing||loading!=p.loading){
            playing=p.playing;loading=p.loading;
            if(play!=null)play.setImageResource(loading?R.drawable.ic_ellipsis:playing?R.drawable.ic_pause_fill:R.drawable.ic_play_fill);
            if(middle!=null)middle.invalidate();
            if(rail!=null)rail.invalidate();
            arrange(true);
        }
    }
    private void build(){
        song=p.song;if(song==null||w==0||w<h)return;
        lyrics=p.lyrics;note=p.lyricNote;playing=p.playing;loading=p.loading;can=Singer.can(a);
        removeAllViews();rail=null;
        View wash=a.at(this,new View(a),0,0,w,h);Design.wash(a,a.db,wash,song,true);
        int room=w-left-right-(can?SingerSlider.KNOB+22:0);
        if(lyrics!=null&&lyrics.plain==null){
            FrameLayout box=new FrameLayout(a);
            LayoutParams under=new LayoutParams(-1,-1);under.topMargin=a.dp(26);
            box.addView(new Words(a,lyrics,song,Math.min(1.7f,Math.max(1.25f,h/300f))),under);
            box.addView(new CountIn(),new LayoutParams(a.dp(90),a.dp(20)));
            middle=a.at(this,box,left,14,room,h-28);
        }else if(lyrics!=null&&!lyrics.plain.equals("Instrumental")){
            ScrollView scroll=new ScrollView(a);scroll.setVerticalScrollBarEnabled(false);
            TextView text=a.text(lyrics.plain,27,UI.WHITE,700);text.setSingleLine(false);text.setLineSpacing(a.dp(8),1);
            scroll.addView(text);middle=a.at(this,scroll,left,14,room,h-28);
        }else{
            LinearLayout box=a.box(false);box.setGravity(Gravity.CENTER);int cover=(int)(h*.42f);
            a.add(box,a.cover(song,16),cover,cover);a.gap(box,12);
            a.add(box,a.label(lyrics!=null?"Instrumental":note,17,UI.WHITE),-2,-2);
            middle=a.at(this,box,left,14,room,h-28);
        }
        int tall=Math.min(250,Math.round(h*.56f));
        singer=can?a.at(this,new SingerSlider(a,()->{}),w-right-SingerSlider.KNOB,(h-tall)/2,SingerSlider.KNOB,tall):null;
        bar=a.at(this,new FrameLayout(a),0,0,w,h);bar.setClipChildren(false);
        a.at(bar,a.cover(song,8),left,14,44,44);
        a.at(bar,a.text(song.title,17,UI.WHITE,700),left+56,14,w-left-right-130,24);
        a.at(bar,a.text(song.artist,14,0xbfffffff,450),left+56,37,w-left-right-130,20);
        a.at(bar,a.circle("Close karaoke",R.drawable.ic_x,false,()->a.askStage(false)),w-right-44,14,44,44);
        int y=h-below-50;
        a.at(bar,a.button("Previous",R.drawable.ic_skip_back_fill,UI.WHITE,11,()->{wake();p.previous();}),left-8,y,48,48);
        play=a.at(bar,a.button("Play or pause",loading?R.drawable.ic_ellipsis:playing?R.drawable.ic_pause_fill:R.drawable.ic_play_fill,UI.WHITE,9,()->{wake();p.toggle();}),left+48,y,48,48);
        a.at(bar,a.button("Next",R.drawable.ic_skip_forward_fill,UI.WHITE,11,()->{wake();p.skip(1);}),left+104,y,48,48);
        rail=a.at(bar,new Rail(),left+172,y,w-left-right-172,50);
        arrange(false);
    }
    /** With the controls on the screen the words keep to the space between them. */
    private void arrange(boolean smooth){
        if(bar==null||middle==null)return;
        boolean on=shown();
        bar.animate().alpha(on?1:0).setDuration(smooth?260:0).start();
        for(int i=0;i<bar.getChildCount();i++)bar.getChildAt(i).setEnabled(on);
        bar.setVisibility(VISIBLE);bar.setImportantForAccessibility(on?IMPORTANT_FOR_ACCESSIBILITY_AUTO:IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS);
        FrameLayout.LayoutParams size=(FrameLayout.LayoutParams)middle.getLayoutParams();
        size.topMargin=a.dp(on?68:12);size.height=a.dp(h-(on?68+below+58:24));middle.setLayoutParams(size);
        if(singer!=null)singer.bringToFront();
    }
    private float x,y;
    public boolean dispatchTouchEvent(MotionEvent e){
        // While the controls are away the bar must not take the tap that brings them back.
        if(bar!=null)bar.setVisibility(shown()?VISIBLE:INVISIBLE);
        int action=e.getActionMasked();
        if(action==MotionEvent.ACTION_DOWN){x=e.getX();y=e.getY();}
        if(action==MotionEvent.ACTION_UP&&Math.hypot(e.getX()-x,e.getY()-y)<a.dp(10)&&!controls)wake();
        else if(action==MotionEvent.ACTION_DOWN&&controls){removeCallbacks(hide);postDelayed(hide,4000);}
        return super.dispatchTouchEvent(e);
    }

    /** Where in the song it is */
    private final class Rail extends View {
        private final Paint paint=new Paint(Paint.ANTI_ALIAS_FLAG);
        private long drag=-1;
        Rail(){super(a);setContentDescription("Song position");}
        protected void onDraw(Canvas c){
            long at=drag>=0?drag:p.position();
            float f=Math.max(0,Math.min(1,at/(float)Math.max(1,p.duration))),y=a.dp(17),r=a.dp(drag>=0?4.5f:2.5f);
            paint.setColor(0x4cffffff);c.drawRoundRect(0,y-r,getWidth(),y+r,r,r,paint);
            paint.setColor(0xe6ffffff);c.drawRoundRect(0,y-r,getWidth()*f,y+r,r,r,paint);
            paint.setTextSize(a.dp(12));paint.setColor(0xc0ffffff);
            c.drawText(UI.time(at),0,a.dp(42),paint);
            String rest="−"+UI.time(p.duration-at);c.drawText(rest,getWidth()-paint.measureText(rest),a.dp(42),paint);
            if(p.playing&&shown())postInvalidateDelayed(120);
        }
        public boolean onTouchEvent(MotionEvent e){
            drag=(long)(Math.max(0,Math.min(1,e.getX()/getWidth()))*p.duration);
            int action=e.getActionMasked();
            if(action==MotionEvent.ACTION_UP)p.seek(drag);
            if(action==MotionEvent.ACTION_UP||action==MotionEvent.ACTION_CANCEL)drag=-1;
            wake();invalidate();return true;
        }
    }
    /** Three dots that go out before the singing begins, after a while without words */
    private final class CountIn extends View {
        private final Paint paint=new Paint(Paint.ANTI_ALIAS_FLAG);
        CountIn(){super(a);setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_NO);}
        private double left(){
            long now=p.position(),before=0;
            if(!p.remote)now+=a.db.prefs.getInt("offset-"+song.key,0);
            for(Lyrics.Line line:lyrics.lines){
                if(line.start()>now)return line.start()-now<4000&&line.start()-before>5000?(line.start()-now)/1000.:-1;
                if(line.end()>now)return -1;
                before=line.end();
            }
            return -1;
        }
        protected void onDraw(Canvas c){
            double time=left();
            if(time>=0)for(int i=0;i<3;i++){
                paint.setColor(Color.argb((int)(255*Math.max(.18,Math.min(1,time-(2-i)))),255,255,255));
                c.drawCircle(a.dp(8+24*i),a.dp(9),a.dp(6.5f),paint);
            }
            if(p.playing)postInvalidateDelayed(time>=0?33:200);
        }
    }
}
