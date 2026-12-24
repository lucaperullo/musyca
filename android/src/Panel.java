package io.github.lucaperullo.musyca;

import android.app.*;
import android.content.*;
import android.graphics.*;
import android.graphics.drawable.*;
import android.os.*;
import android.view.*;
import android.widget.*;
import android.text.*;
import java.util.*;

class Panel extends FrameLayout {
    final Main a;final Playback p;
    int mode,w,h,top,base;
    float startX,startY;
    Song current;Lyrics lyrics;boolean playing,loading;
    ImageView play;
    TextView title,timing;
    Timeline timeline;
    ImageView hero;
    TextView byline;
    View content;
    GlassSlider volume;
    boolean adjusting,remoteLayout;
    TV shownTV;
    boolean shownFetching;
    void volumeChanged(){
        if(volume!=null&&p.remote&&!adjusting&&a.speakers.status!=null)
            volume.setProgress((int)Math.round(100*a.speakers.status.optDouble("gain",1)));
        if(volume!=null&&p.tv!=null&&!adjusting)volume.setProgress(p.tvVolume);
    }
    void addVolume(int y){
        int inset=28;
        a.at(this,a.icon(R.drawable.ic_quiet,0xbfffffff,0),inset-2,y+14,17,17);
        a.at(this,a.icon(R.drawable.ic_speaker,0xbfffffff,0),w-inset-17,y+14,18,18);
        volume=a.at(this,new GlassSlider(a,true),inset+22,y,w-inset*2-44,46);
        volume.immersive=true;
        android.media.AudioManager audio=a.getSystemService(android.media.AudioManager.class);
        volume.setMax(p.remote||p.tv!=null?100:audio.getStreamMaxVolume(3));
        if(!p.remote&&p.tv==null)volume.setProgress(audio.getStreamVolume(3));else volumeChanged();
        volume.setOnSeekBarChangeListener(new SeekBar.OnSeekBarChangeListener(){
            public void onStartTrackingTouch(SeekBar s){adjusting=true;}
            public void onProgressChanged(SeekBar s,int progress,boolean user){
                if(user&&!p.remote&&p.tv==null)audio.setStreamVolume(3,progress,0);
            }
            public void onStopTrackingTouch(SeekBar s){
                adjusting=false;
                if(p.tv!=null)p.setTVVolume(s.getProgress());
                else if(p.remote)a.speakers.send(Store.obj("action","setGain","gain",s.getProgress()/100.));
            }
        });
    }
    Panel(Main activity){
        super(activity);a=activity;p=a.player;w=a.sw;h=a.sh;top=Math.max(a.top,Math.round(h*.07f));a.scrollRate(this);setClickable(true);refresh();
    }
    void update(){
        if(timeline!=null){timeline.previous=-1;timeline.invalidate();}
        if(content!=null)content.invalidate();
        volumeChanged();
        if(!Objects.equals(current,p.song)||remoteLayout!=p.remote||shownTV!=p.tv||shownFetching!=p.fetching||mode==1&&lyrics!=p.lyrics){refresh();return;}
        current=p.song;
        if(current==null)return;
        if(playing!=p.playing||loading!=p.loading){
            playing=p.playing;loading=p.loading;
            play.setImageResource(loading?R.drawable.ic_ellipsis:playing?R.drawable.ic_pause_fill:R.drawable.ic_play_fill);
            if(mode==0)hero.animate().scaleX(playing?1f:.93f).scaleY(playing?1f:.93f).setDuration(180).start();
        }
        if(!p.byline().contentEquals(byline.getText()))byline.setText(p.byline());
        if(mode==2&&upcoming!=null&&!upcoming.unchanged())upcoming.redraw(false);
        if(timing!=null)timing.setText(note());
    }
    void moveIn(View v,View old){
        if(v==null||old==null||!android.animation.ValueAnimator.areAnimatorsEnabled())return;
        FrameLayout.LayoutParams before=(FrameLayout.LayoutParams)old.getLayoutParams();
        FrameLayout.LayoutParams after=(FrameLayout.LayoutParams)v.getLayoutParams();
        v.setPivotX(0);v.setPivotY(0);
        v.setTranslationX(before.leftMargin-after.leftMargin+old.getTranslationX());
        v.setTranslationY(before.topMargin-after.topMargin+old.getTranslationY());
        float finalScale=v.getScaleX();
        if(v==hero){
            v.setScaleX(old.getScaleX()*before.width/after.width);
            v.setScaleY(old.getScaleY()*before.height/after.height);
        }
        v.animate().translationX(0).translationY(0).scaleX(finalScale).scaleY(finalScale)
           .setInterpolator(Design.SHEET).setDuration(260).start();
    }
    void mode(int i){
        ImageView oldArt=hero;
        TextView oldTitle=title,oldArtist=byline;
        mode=i;content=null;refresh();
        moveIn(hero,oldArt);moveIn(title,oldTitle);moveIn(byline,oldArtist);
        if(content!=null){content.setTranslationY(a.dp(5));content.animate().translationY(0).setInterpolator(Design.EASE).setDuration(160).start();}
        if(hero!=null)hero.bringToFront();
        title.bringToFront();byline.bringToFront();
    }
    String note(){return p.loopA>=0?"↻  Stop loop":"≋   "+p.lyricNote;}
    void refresh(){
        removeAllViews();remoteLayout=p.remote;shownTV=p.tv;shownFetching=p.fetching;content=null;upcoming=null;current=p.song;if(current==null)return;playing=p.playing;loading=p.loading;lyrics=p.lyrics;timing=null;
        setBackgroundColor(0xff09090c);
        View wash=a.at(this,new View(a),0,top,w,h);
        Design.continuous(wash,a.dp(34),true);
        Design.wash(a,a.db,wash,current,true);
        a.at(this,a.tap(new View(a),a::closePlayer),w/2-50,top,100,33).setContentDescription("Minimise player");
        a.at(this,new View(a),w/2-21,top+14,42,5).setBackground(UI.shape(0x66ffffff,a.dp(5),0));
        int bottom=h-Math.max(27,a.bottom)-6;
        int controls=bottom-186;
        int bar=controls-55;
        int side=29;
        int region=bar-top-34;
        int coverSize=Math.max(100,Math.min(w-2*side,region-59));
        int extra=Math.max(0,region-coverSize-56);
        boolean small=mode!=0;
        int header=small?top+36:top+34+coverSize+3*extra/4;
        int size=small?52:coverSize;
        hero=a.at(this,a.cover(current,small?4:16),small?side:(w-size)/2,small?header:top+34+extra/4,size,size);
        hero.setElevation(a.dp(11));if(!playing&&!small){hero.setScaleX(.93f);hero.setScaleY(.93f);}
        int tx=small?side+62:side;
        title=a.at(this,a.text(current.title,small?17:21,UI.WHITE,700),tx,header,w-tx-156,28);
        byline=a.at(this,a.text(p.byline(),small?15:18,0xbfffffff,430),tx,header+28,w-tx-156,24);
        a.at(this,a.heart(current),w-155,header+3,45,46);
        a.at(this,a.thumb(current,UI.WHITE),w-111,header+4,41,44);
        ImageView options=a.at(this,a.button("More",R.drawable.ic_ellipsis,UI.WHITE,10,()->a.songMenu(current)),w-67,header+7,38,38);
        options.setTag("optical");options.setBackground(UI.shape(0x22ffffff,a.dp(19),0));
        if(mode==1){
            if(lyrics!=null&&lyrics.plain!=null){
                ScrollView scroll=a.at(this,new ScrollView(a),29,header+69,w-58,bar-header-119);
                content=scroll;
                TextView text=a.text(lyrics.plain,SettingsPanel.lyricSize(a.db)*.86f,UI.WHITE,700);
                text.setSingleLine(false);text.setLineSpacing(a.dp(7),1);
                scroll.addView(text);
            }else if(lyrics!=null){
                Words view=new Words();content=view;a.at(this,view,29,header+69,w-58,bar-header-119);
            }else{
                TextView hint=a.at(this,a.label(p.lyricNote,19,0xccffffff),25,header+112,w-50,90);hint.setSingleLine(false);
                a.at(this,a.tap(a.label("Import timed lyrics",16,UI.WHITE),()->a.choose(12)),50,header+204,w-100,48);
            }
            a.at(this,a.button("Find a line",R.drawable.ic_search,UI.WHITE,11,this::findLine),23,bar-46,44,44);
            timing=a.at(this,a.tap(a.label(note(),12,0xddffffff),this::adjust),w/2-67,bar-40,134,33);
            timing.setBackground(UI.shape(0x20ffffff,a.dp(22),0));
        }
        if(mode==2)queue(header+59,bar-header-62);
        timeline=a.at(this,new Timeline(),side,bar,w-2*side,54);
        int delta=p.remote?104:80;
        a.at(this,a.button("Previous",R.drawable.ic_skip_back_fill,UI.WHITE,9,p::previous),w/2-delta-29,controls+8,58,58);
        play=a.at(this,a.button("Play or pause",loading?R.drawable.ic_ellipsis:playing?R.drawable.ic_pause_fill:R.drawable.ic_play_fill,UI.BLACK,19,p::toggle),w/2-37,controls,74,74);
        play.setTag("optical");play.setBackground(UI.shape(UI.WHITE,a.dp(37),0));
        a.at(this,a.button("Next",R.drawable.ic_skip_forward_fill,UI.WHITE,9,()->p.skip(1)),w/2+delta-29,controls+8,58,58);
        if(!p.remote){
            a.at(this,a.button("Sleep timer",R.drawable.ic_moon,p.sleepEnd||p.sleepAt>0?UI.WHITE:0xbfffffff,12,this::sleep),18,controls+15,44,44);
            a.at(this,a.button("Repeat",p.repeat==2?R.drawable.ic_repeat_1:R.drawable.ic_repeat,p.repeat==0?0xbfffffff:UI.WHITE,12,()->{
                p.repeat=(p.repeat+1)%3;refresh();a.toast(new String[]{"Repeat off","Repeat queue","Repeat song"}[p.repeat]);
            }),w-62,controls+15,44,44);
        }
        addVolume(bottom-99);
        ImageView lyricsButton=a.at(this,a.button("Karaoke",R.drawable.ic_message_square_quote,UI.WHITE,10,()->mode(mode==1?0:1)),side,bottom-48,46,46);
        ImageView queueButton=a.at(this,a.button("Queue",R.drawable.ic_list_music,UI.WHITE,10,()->mode(mode==2?0:2)),w-side-46,bottom-48,46,46);
        if(mode!=0)(mode==1?lyricsButton:queueButton).setBackground(UI.shape(0x34ffffff,a.dp(14),0));
        // While the home plays, the sound can be taken off it from right beside the output.
        int named=Math.max(80,Math.min(122,w-2*side-200)),left=w/2-(named+100)/2;
        LinearLayout output=a.at(this,a.tap(a.box(true),a::route),p.remote?left:w/2-46,bottom-53,p.remote?named:92,56);
        if(p.remote){
            TextView here=a.at(this,a.tap(a.label(p.fetching?"Fetching…":"Play here",13,UI.WHITE),p::playHere),left+named+8,bottom-53,92,56);
            here.setBackground(UI.shape(0x46ffffff,a.dp(29),0));here.setTag("optical");here.setEnabled(!p.fetching);
        }
        output.setGravity(Gravity.CENTER);output.setBackground(UI.shape(0x46ffffff,a.dp(29),0));output.setTag("optical");
        a.add(output,a.icon(p.tv!=null?R.drawable.ic_tv:p.remote?R.drawable.ic_speaker:R.drawable.ic_smartphone,UI.WHITE,0),17,17);
        TextView where=a.label(p.tv!=null?"TV":p.remote?a.db.prefs.getString("homeName","Home"):"Phone",13,UI.WHITE);where.setMaxWidth(a.dp(named-38));
        a.gap(output,5);a.add(output,where,-2,-1);
    }
    Upcoming upcoming;
    void queue(int y,int height){
        ScrollView sc=a.at(this,new ScrollView(a),29,y,w-58,height);
        a.scrollRate(sc);sc.setVerticalScrollBarEnabled(false);content=sc;
        upcoming=new Upcoming(a,p.remote);sc.addView(upcoming);
    }
    void sleep(){
        a.menu("Sleep timer",i->{
            if(i==5){
                EditText min=new EditText(a);min.setInputType(2);min.setHint("Minutes");
                new AlertDialog.Builder(a).setTitle("Sleep timer").setView(min).setPositiveButton("Set",(d,k)->{
                    try{int n=Integer.parseInt(min.getText().toString());if(n<1||n>1440)throw new NumberFormatException();timer(n);}catch(NumberFormatException e){a.toast("Use 1 to 1440 minutes");}
                }).show();
            }else timer(new int[]{15,30,60,-1,0}[i]);
        },"15 minutes","30 minutes","60 minutes","End of song","Off","Custom");
    }
    void timer(int n){p.sleepAt=n>0?SystemClock.elapsedRealtime()+60000L*n:0;p.sleepEnd=n==-1;refresh();}
    void adjust(){
        if(p.remote){a.toast("Timing follows the shared player");return;}
        if(p.loopA>=0){p.loopA=p.loopB=-1;refresh();return;}
        String key="offset-"+current.key;int offset=a.db.prefs.getInt(key,0);
        a.menu(String.format(Locale.getDefault(),"Lyrics  %+.1f s",offset/1000f),i->{
            if(i==3){findLine();return;}
            a.db.prefs.edit().putInt(key,i==2?0:offset+(i==0?100:-100)).apply();refresh();
        },"Advance 0.1 s","Delay 0.1 s","Reset","Find a line");
    }
    void findLine(){
        if(lyrics==null||lyrics.lines.isEmpty()){a.toast("No synced lyrics");return;}
        LinearLayout l=a.box(false);EditText input=a.add(l,new EditText(a),-1,55);input.setHint("Search lyrics");
        ListView list=a.add(l,new ListView(a),-1,360);ArrayList<String> labels=new ArrayList<>();
        for(Lyrics.Line line:lyrics.lines)labels.add(UI.time(line.start())+"   "+line.label());
        ArrayAdapter<String> adapter=new ArrayAdapter<>(a,android.R.layout.simple_list_item_1,new ArrayList<>(labels));list.setAdapter(adapter);
        AlertDialog dlg=new AlertDialog.Builder(a).setTitle("Find a line").setView(l).show();
        input.addTextChangedListener(new TextWatcher(){
            public void beforeTextChanged(CharSequence s,int a,int b,int c){}
            public void onTextChanged(CharSequence s,int a,int b,int c){}
            public void afterTextChanged(Editable s){adapter.getFilter().filter(s);}
        });
        list.setOnItemClickListener((v,row,i,id)->{int j=labels.indexOf(adapter.getItem(i));if(j>=0&&lyrics!=null)p.seek(lyrics.lines.get(j).start());dlg.dismiss();mode(1);});
    }
    public boolean onInterceptTouchEvent(MotionEvent e){
        float x=e.getX(),y=e.getY();
        if(e.getActionMasked()==0){startX=x;startY=y;}
        if(e.getActionMasked()==2&&(mode==0||startY<a.dp(top+90))&&startY<timeline.getTop()&&Math.abs(y-startY)+Math.abs(x-startX)>a.dp(18))return true;
        return false;
    }
    public boolean onTouchEvent(MotionEvent e){
        float x=e.getX()-startX,y=e.getY()-startY;
        if(e.getActionMasked()==2){
            if(mode==0&&hero!=null&&Math.abs(x)>1.5f*Math.abs(y))hero.setTranslationX(x*.2f);
            else if(startY<a.dp(top+90))setTranslationY(Math.max(0,y));
        }
        if(e.getActionMasked()==1||e.getActionMasked()==3){
            if(hero!=null)hero.animate().translationX(0).setDuration(220).setInterpolator(Design.EASE).start();
            if(y>a.dp(100)&&startY<a.dp(top+90))a.closePlayer();
            else{animate().translationY(0).setInterpolator(Design.SHEET).setDuration(280).start();if(e.getActionMasked()==1&&Math.abs(x)>a.dp(65)&&Math.abs(x)>Math.abs(y)*1.5f)p.skip(x<0?1:-1);}
        }
        return true;
    }
    class Timeline extends View{
        Paint paint=new Paint(3);long drag=-1,previous=-1;String left="",right="";
        Timeline(){super(a);setContentDescription("Song position");a.scrollRate(this);}
        protected void onDraw(Canvas c){
            long value=drag>=0?drag:p.position();float f=Math.min(1,value/(float)Math.max(1,p.duration));int y=a.dp(16),r=a.dp(drag>=0?4:2.4f);
            paint.setColor(0x58ffffff);c.drawRoundRect(0,y-r,getWidth(),y+r,r,r,paint);
            paint.setColor(UI.WHITE);c.drawRoundRect(0,y-r,getWidth()*f,y+r,r,r,paint);
            if(drag>=0&&!Optics.available){
                float x=Math.max(a.dp(18),Math.min(getWidth()-a.dp(18),f*getWidth()));
                paint.setColor(0x6effffff);c.drawRoundRect(x-a.dp(18),y-a.dp(12),x+a.dp(18),y+a.dp(12),a.dp(13),a.dp(13),paint);
                paint.setStyle(Paint.Style.STROKE);paint.setStrokeWidth(a.dp(1));paint.setColor(0xeeffffff);
                c.drawRoundRect(x-a.dp(18),y-a.dp(12),x+a.dp(18),y+a.dp(12),a.dp(13),a.dp(13),paint);paint.setStyle(Paint.Style.FILL);
            }
            if(previous!=value/1000){left=UI.time(value);right="−"+UI.time(p.duration-value);previous=value/1000;}
            paint.setColor(0xd0ffffff);paint.setTextSize(a.dp(12));c.drawText(left,0,a.dp(43),paint);c.drawText(right,getWidth()-paint.measureText(right),a.dp(43),paint);
            if(p.playing&&drag<0)postInvalidateOnAnimation();
        }
        public boolean onTouchEvent(MotionEvent e){
            drag=(long)(Math.min(1,Math.max(0,e.getX()/getWidth()))*p.duration);
            int action=e.getActionMasked();
            if(action==MotionEvent.ACTION_DOWN||action==MotionEvent.ACTION_MOVE){
                float x=Math.max(a.dp(12),Math.min(getWidth()-a.dp(12),e.getX()));
                a.root.scrub(this,x,a.dp(16),action==MotionEvent.ACTION_DOWN);
            }else if(action==MotionEvent.ACTION_UP||action==MotionEvent.ACTION_CANCEL){
                a.root.up(this);if(action==MotionEvent.ACTION_UP)p.seek(drag);drag=-1;
            }
            invalidate();return true;
        }
    }
    class Words extends View {
        final Paint paint=new Paint(3);
        final ArrayList<Placed> layout=new ArrayList<>();
        final Lyrics source=lyrics;
        final float[] y=new float[source.lines.size()+1];
        final int offset=p.remote?0:a.db.prefs.getInt("offset-"+current.key,0);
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
        float fit(float length){return a.dp(length*SettingsPanel.lyricSize(a.db)/28);}
        Words(){super(a);paint.setTypeface(Typeface.create(Typeface.DEFAULT,740,false));paint.setTextSize(fit(28));paint.setLetterSpacing(-.026f);a.scrollRate(this);}
        protected void onSizeChanged(int width,int height,int oldW,int oldH){
            layout.clear();float pos=0,space=paint.measureText(" ");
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
}
