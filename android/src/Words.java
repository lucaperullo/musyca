package io.github.lucaperullo.musyca;

import android.graphics.*;
import android.os.SystemClock;
import android.view.*;
import java.util.*;

/** Timed lyrics: the line that is sung stays in place, and its words fill up as they are sung. */
final class Words extends View {
    final Main a;final Playback p;final Song song;
    /** How much larger than in the player */
    final float scale;
    final Paint paint=new Paint(3);
    final ArrayList<Placed> layout=new ArrayList<>();
    final Lyrics source;
    final float[] y;
    final int offset;
    float scroll=0,down,initial;int active=-1;
    long last,manual,pressed;boolean dragging;
    class Placed{
        Lyrics.Word word;int line;float x,y,w;float[] widths;
        Placed(Lyrics.Word word,int line,float x,float y,float width){
            this.word=word;this.x=x;this.y=y;this.line=line;w=width;
            widths=new float[word.text.length()+1];
            for(int i=1;i<widths.length;i++)widths[i]=paint.measureText(word.text,0,i);
        }
    }
    /** What the chosen size of the lyrics makes of a length drawn for the medium one */
    float fit(float length){return a.dp(length*scale*SettingsPanel.lyricSize(a.db)/28);}
    Words(Main a,Lyrics source,Song song,float scale){
        super(a);this.a=a;p=a.player;this.source=source;this.song=song;this.scale=scale;y=new float[source.lines.size()+1];
        offset=p.remote?0:a.db.prefs.getInt("offset-"+song.key,0);
        paint.setTypeface(Typeface.create(Typeface.DEFAULT,740,false));paint.setTextSize(fit(28));paint.setLetterSpacing(-.026f);a.scrollRate(this);
        if(scale>1){setVerticalFadingEdgeEnabled(true);setFadingEdgeLength(a.dp(30));}
    }
    /** On the stage the lines fade at the edges. */
    protected float getTopFadingEdgeStrength(){return scroll>1?1:0;}
    protected float getBottomFadingEdgeStrength(){return 1;}
    protected void onSizeChanged(int width,int height,int oldW,int oldH){
        layout.clear();last=0;float pos=0,space=paint.measureText(" ");
        for(int i=0;i<source.lines.size();i++){
            y[i]=pos;float x=0;
            for(Lyrics.Word word:source.lines.get(i).words){
                float size=paint.measureText(word.text);if(x>0&&x+size>width){pos+=fit(35);x=0;}
                layout.add(new Placed(word,i,x,pos+fit(28),size));x+=size+space;
            }
            pos+=fit(56);
        }
        y[source.lines.size()]=pos;
    }
    protected void onDraw(Canvas c){
        long now=SystemClock.uptimeMillis(),t=p.position()+offset;
        int k=0;while(k+1<source.lines.size()&&source.lines.get(k+1).start()<=t)k++;
        float target=Math.max(0,y[k]-getHeight()*.32f);
        if(last==0)scroll=target;
        if(now>manual&&!dragging)scroll+=(target-scroll)*(1-Math.exp(-Math.min(50,now-last)/108.0));
        last=now;active=k;
        for(int i=0;i<layout.size();i++){
            Placed g=layout.get(i);float baseline=g.y-scroll;if(baseline<0)continue;if(baseline>getHeight()+fit(32))break;
            Lyrics.Word word=g.word;
            paint.setColor(g.line==k?0x85ffffff:0x60ffffff);c.drawText(word.text,g.x,baseline,paint);
            if(g.line!=k||t<word.start)continue;
            float f=Math.min(1,(t-word.start)/(float)Math.max(1,word.end-word.start))*(g.widths.length-1);
            int n=(int)f;float edge=g.widths[n];
            if(n+1<g.widths.length)edge+=(g.widths[n+1]-edge)*(f-n);
            c.save();c.clipRect(g.x-a.dp(2),0,g.x+edge+(t>=word.end?a.dp(2):0),getHeight());
            paint.setColor(UI.WHITE);c.drawText(word.text,g.x,baseline,paint);c.restore();
        }
        if(p.playing||Math.abs(target-scroll)>1&&now>manual&&!dragging)postInvalidateOnAnimation();
    }
    public boolean onTouchEvent(MotionEvent e){
        float pos=e.getY();int action=e.getActionMasked();long now=SystemClock.uptimeMillis();
        if(action==0){pressed=now;down=pos;initial=scroll;dragging=true;}
        if(action==2){scroll=Math.max(0,Math.min(y[y.length-1]-fit(35),initial+down-pos));manual=now+3200;}
        if(action==1||action==3){
            dragging=false;
            if(action==1&&Math.abs(pos-down)<a.dp(10)){
                int i=0;while(i+1<source.lines.size()&&y[i+1]<pos+scroll)i++;
                Lyrics.Line line=source.lines.get(i);
                p.loopA=p.loopB=-1;if(!p.remote&&now-pressed>450){p.loopA=Math.max(0,line.start()-320);p.loopB=line.end()+370;a.toast("Looping line");}
                p.seek(Math.max(0,line.start()-180));manual=0;
            }
        }
        invalidate();return true;
    }
}
