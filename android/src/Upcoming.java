package io.github.lucaperullo.musyca;

import android.app.*;
import android.graphics.*;
import android.graphics.drawable.*;
import android.view.*;
import android.widget.*;
import android.text.*;
import java.util.*;
import org.json.*;

// One queue presentation for the player and the shared-speaker sheet.
final class Upcoming extends LinearLayout {
    final Main a;
    final Playback p;
    final Speakers room;
    final boolean shared;
    boolean history;
    int index;
    String revision;
    List<Song> tracks;
    final int dim=0xbaffffff;
    Upcoming(Main app,boolean shared){
        super(app);
        this.shared=shared;a=app;p=a.player;room=a.speakers;
        setOrientation(VERTICAL);setClipChildren(false);setClipToPadding(false);
        setPadding(0,a.dp(13),0,a.dp(22));
        redraw(false);
    }
    void redraw(boolean animate){
        removeAllViews();
        tracks=new ArrayList<>(shared?room.queue:p.queue);
        index=shared?room.index:p.index;
        revision=room.revision;
        int n=tracks.size();
        List<Integer> positions=new ArrayList<>();
        if(history){for(int i=Math.min(n,index)-1;i>=0;i--)positions.add(i);}
        else{for(int i=index+1;i<n;i++)positions.add(i);}
        int secs=0;for(int i:positions)secs+=tracks.get(i).seconds;
        LinearLayout h=a.add(this,a.box(true),-1,48);
        LinearLayout caption=a.add(h,a.box(false),0,-2);
        a.add(caption,a.text(history?"History":"Up Next",24,UI.WHITE,725),-1,29);
        LinearLayout meta=a.add(caption,a.box(true),-1,19);
        a.add(meta,a.icon(shared?R.drawable.ic_laptop:p.tv!=null?R.drawable.ic_tv:R.drawable.ic_smartphone,dim,0),14,14);
        a.gap(meta,5);
        int count=positions.size();
        String summary=count+(count==1?" song":" songs")+(secs>=60?"  ·  "+(secs>=3600?secs/3600+"h "+secs/60%60+"m":secs/60+" min"):"");
        a.add(meta,a.text(summary,12,dim,500),0,-1);
        if(history)control(h,"Up Next",R.drawable.ic_chevron_left,()->{history=false;redraw(true);});
        else{
            control(h,"Add songs",R.drawable.ic_plus,this::picker);
            a.gap(h,8);control(h,"Queue options",R.drawable.ic_ellipsis,this::options);
        }
        a.gap(this,14);
        Set<String> ready=new HashSet<>(room.saved), preparing=new HashSet<>();
        if(shared&&!history&&room.status!=null&&count>0){
            Set<String> buffered=new HashSet<>();
            room.readSet(buffered,room.status.optJSONArray("buffered"));ready.addAll(buffered);
            room.readSet(preparing,room.status.optJSONArray("preparing"));
            int total=Math.min(3,count),done=0;
            for(int i=0;i<total;i++){
                Song next=tracks.get(positions.get(i));
                if(!next.online()||ready.contains(next.video))done++;
            }
            String label=done==total?(total==1?"Next song ready":"Next "+total+" songs ready"):done+" of "+total+" ready";
            a.add(this,a.text(label,12,done==total?0xff67e8cb:dim,550),-1,24);
        }
        if(positions.isEmpty()){
            LinearLayout empty=a.add(this,a.box(false),-1,186);empty.setGravity(Gravity.CENTER);
            a.add(empty,a.icon(R.drawable.ic_list_music,dim,2),38,38);
            a.add(empty,a.label(history?"No earlier songs":"You’re all caught up",17,UI.WHITE),-1,46);
            if(!history){
                TextView add=a.add(empty,a.tap(a.label("Add songs",15,UI.WHITE),this::picker),136,40);
                add.setBackground(UI.shape(0x20ffffff,a.dp(22),0x38ffffff));
            }
        }
        for(int i=0;i<positions.size();i++){
            int pos=positions.get(i);boolean first=i==0;
            Song s=tracks.get(pos);
            LinearLayout row=a.add(this,a.tap(a.box(true),()->select(pos)), -1,first?74:62);
            if(first){
                GradientDrawable card=new GradientDrawable(GradientDrawable.Orientation.TL_BR,new int[]{0x2bffffff,0x10ffffff});
                card.setCornerRadius(a.dp(21));card.setStroke(a.dp(.7f),0x34ffffff);
                row.setBackground(card);Design.continuous(row,a.dp(21),false);
            }
            int size=first?52:44;
            a.add(row,a.cover(s,first?12:10),size,size,first?11:1,0,12,0);
            LinearLayout names=a.add(row,a.box(false),0,-2);
            a.add(names,a.text(s.title,16,UI.WHITE,first?620:520),-1,22);
            String note="";
            if(shared&&!history&&s.online()&&room.status!=null){
                JSONObject issues=room.status.optJSONObject("bufferIssues");
                if(preparing.contains(s.video))note="Preparing · ";
                else if(ready.contains(s.video))note=room.saved.contains(s.video)?"Saved · ":"Buffered · ";
                else if(issues!=null&&issues.has(s.video))note="Offline unavailable · ";
            }
            a.add(names,a.text(note+s.artist,13,dim,420),-1,19);
            a.add(row,a.text(s.seconds>0?UI.time((long)(s.seconds*1000)):"",12,dim,440),-2,44,4,0,0,0);
            a.add(row,a.button("Options for "+s.title,R.drawable.ic_ellipsis,UI.WHITE,9,()->actions(pos,s)),38,40);
            row.setOnLongClickListener(v->{actions(pos,s);return true;});
            if(first)a.gap(this,6);
            else if(i+1<count)a.add(this,new View(a),-1,1,57,0,0,0).setBackgroundColor(0x17ffffff);
        }
        if(animate){setTranslationY(a.dp(6));setAlpha(.38f);animate().translationY(0).alpha(1).setInterpolator(Design.SHEET).setDuration(240).start();}
    }
    void control(LinearLayout h,String title,int icon,Runnable onClick){
        ImageView v=a.add(h,a.button(title,icon,UI.WHITE,9,onClick),36,36);
        v.setBackground(UI.shape(0x18ffffff,a.dp(18),0x42ffffff));
        if(getContext()==a)v.setTag("optical");
    }
    JSONObject command(String name){return Store.obj("action",name,"expected",index,"revision",revision);}
    boolean unchanged(){
        if(shared)return index==room.index&&Objects.equals(revision,room.revision);
        return index==p.index&&tracks.equals(p.queue);
    }
    void select(int pos){
        if(!unchanged()){redraw(true);return;}
        if(shared){JSONObject cmd=command("select");Store.put(cmd,"index",pos);room.send(cmd);}
        else p.play(tracks,pos);
        if(history){history=false;redraw(true);}
    }
    void move(int pos,int to){
        if(!unchanged()){redraw(true);return;}
        if(shared){
            JSONObject cmd=command("move");Store.put(cmd,"index",pos);Store.put(cmd,"to",to);room.send(cmd);
        }else{p.queue.add(to,p.queue.remove(pos));redraw(true);}
    }
    void options(){
        List<String> options=new ArrayList<>();
        options.add(history?"Up Next":"History");
        if(tracks.size()>index+2)options.add("Shuffle upcoming");
        if(tracks.size()>index+1)options.add("Clear upcoming");
        a.menu("Queue",options,i->{
            if(!unchanged()){redraw(true);return;}
            switch(options.get(i)){
                case "Shuffle upcoming":
                    if(shared)room.send(command("shuffle"));
                    else{Collections.shuffle(p.queue.subList(index+1,p.queue.size()));redraw(true);}
                    break;
                case "Clear upcoming":
                    new AlertDialog.Builder(a).setMessage("Clear upcoming songs? The current song will keep playing.")
                        .setNegativeButton("Cancel",null).setPositiveButton("Clear upcoming",(d,k)->{
                            if(!unchanged()){redraw(true);return;}
                            if(shared)room.send(command("trim"));
                            else{p.queue.subList(index+1,p.queue.size()).clear();redraw(true);}
                        }).show();
                    break;
                default:history=!history;redraw(true);
            }
        });
    }
    void actions(int i,Song song){
        List<String> opts=new ArrayList<>();
        if(i>index){
            if(i>index+1){opts.add("Play next");opts.add("Move up");}
            if(i+1<tracks.size())opts.add("Move down");
        }
        opts.add("Add to Playlist");
        if(i>index)opts.add("Remove from queue");
        a.menu(song.title,opts,k->{
            if(!unchanged()){redraw(true);return;}
            switch(opts.get(k)){
                case "Play next":move(i,index+1);break;
                case "Move up":move(i,i-1);break;
                case "Move down":move(i,i+1);break;
                case "Add to Playlist":a.addTo(song);break;
                case "Remove from queue":
                    if(shared){JSONObject cmd=command("remove");Store.put(cmd,"index",i);room.send(cmd);}
                    else{p.queue.remove(i);redraw(true);}
                    break;
            }
        });
    }
    void picker(){new AddSongs(a,shared,()->redraw(true));}
}
