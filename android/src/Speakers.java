package io.github.lucaperullo.musyca;

import android.app.*;
import android.graphics.*;
import android.view.*;
import android.widget.*;
import java.util.*;
import org.json.*;

final class Speakers {
    final Main a;final Store db;final Playback player;
    JSONObject status;
    final List<Song> queue=new ArrayList<>();
    boolean editing;
    final Set<String> saved=new HashSet<>(), pending=new HashSet<>(),failed=new HashSet<>();
    boolean syncingHearts;
    TextView saveButton;
    void readSet(Set<String> ids,JSONArray data) {
        ids.clear();
        if(data!=null)for(int i=0;i<data.length();i++)ids.add(data.optString(i));
    }
    void syncHearts(){
        if(db.localHostOnly()||syncingHearts||!db.online||status==null||!status.has("saved"))return;
        List<Song> missing=new ArrayList<>();
        for(Song s:db.hearts){
            if(!s.online()||saved.contains(s.video)||pending.contains(s.video)||failed.contains(s.video))continue;
            if(missing.size()+pending.size()>=50)break;
            missing.add(s);
        }
        if(missing.isEmpty())return;
        syncingHearts=true;
        Store.serial.execute(()->{
            try{
                for(Song song:missing){
                    JSONObject reply=player.room.read(saveCommand(song,false));
                    a.runOnUiThread(()->{if(!a.isDestroyed())player.room.accept(reply);});
                }
            }catch(Exception e){android.util.Log.w("Home","Favourites waiting for server");}
            finally{a.runOnUiThread(()->syncingHearts=false);}
        });
    }
    String saveLabel(Song song){
        if(saved.contains(song.video))return "Saved on server";
        if(pending.contains(song.video)){
            boolean active=status!=null&&song.video.equals(status.optString("downloading"));
            String extra=active?" · "+status.optInt("progress")+"%":"";
            return (player.hearts.contains(song)?"Saving favourite":"Cancel offline save")+extra;
        }
        return failed.contains(song.video)?"Retry offline save":"Save offline on server";
    }
    JSONObject saveCommand(Song song,boolean cancel){
        return Store.obj("action",cancel?"cancelSave":"save","tracks",new JSONArray().put(song.json()));
    }
    void saveOffline(Song song){
        if(saved.contains(song.video)){a.toast("Already in your home library");return;}
        if(pending.contains(song.video)&&player.hearts.contains(song)){a.toast("Saving your favourite at home");return;}
        send(saveCommand(song,pending.contains(song.video)));
    }
    int index;
    TextView title,sub,time,volume;
    FrameLayout jacket;
    ImageView toggle;
    LinearLayout list;
    SeekBar gain,seek;
    Dialog sheet;
    String revision="";
    Speakers(Main main){a=main;db=a.db;player=a.player;}
    void forget(){
        if(sheet!=null)sheet.dismiss();
        status=null;index=0;revision="";queue.clear();saved.clear();pending.clear();failed.clear();
    }
    Song current(){return index>=0&&index<queue.size()?queue.get(index):null;}
    boolean playing(){return status!=null&&status.optBoolean("playing");}
    /** What plays on this phone and could go on there */
    Song mine(){Song s=player.song;return s!=null&&!player.remote&&!playing()&&player.room.homeCanPlay(db.live(s))?s:null;}
    void attach(LinearLayout parent){
        LinearLayout row=a.add(parent,a.tap(a.box(true),this::open),-1,59,0,6,0,1);
        row.setBackground(UI.shape(0x12ffffff,a.dp(19),0));Design.continuous(row,a.dp(19),false);
        a.add(row,a.icon(R.drawable.ic_audio_lines,0xff55e1ce,8),39,40,6,0,6,0);
        LinearLayout stack=a.add(row,a.box(false),0,-2);
        title=a.add(stack,a.text("",15,UI.WHITE,600),-1,21);
        sub=a.add(stack,a.text("",12,UI.GREY,450),-1,18);
        toggle=a.add(row,a.tintButton(a.button("Pause or resume speakers",R.drawable.ic_play_fill,UI.PINK,11,this::press),7),39,42,4,0,8,0);
        a.add(row,a.tintButton(a.button("Speaker queue and volume",R.drawable.ic_sliders_horizontal,UI.PINK,12,this::open),7),42,42,0,0,15,0);
        update(false);
    }
    void tick(){if(sheet!=null)update(false);}
    void poll(){player.room.follow();}
    void send(JSONObject cmd){
        player.room.request(cmd,()->{
            if(a.isDestroyed())return;
            switch(cmd.optString("action")){
                case "save":a.toast("Saving offline at home");break;
                case "cancelSave":a.toast("Offline save cancelled");break;
                case "add":a.toast("Added at home");break;
                case "insert":a.toast("Playing next at home");break;
            }
        });
    }
    void receive(JSONObject state){
        if(status!=null&&state.optLong("sequence")<status.optLong("sequence"))return;
        if(!state.isNull("issue")&&(status==null||!state.optString("issue").equals(status.optString("issue"))))a.toast(state.optString("issue"));
        boolean changed=!revision.equals(state.optString("revision"))||index!=state.optInt("currentIndex")||status==null;
        boolean availability=status==null;
        if(!availability)for(String key:new String[]{"buffered","saved","preparing","bufferIssues"})
            if(!status.optString(key).equals(state.optString(key)))availability=true;
        int count=saved.size();
        if(status!=null&&a.alerts.enabled("sharedNotices")&&state.optJSONArray("tracks")!=null){
            List<Song> fresh=resolve(db,state);
            if(!queue.isEmpty()&&fresh.size()>queue.size()&&fresh.subList(0,queue.size()).equals(queue)){
                Song added=fresh.get(fresh.size()-1);
                a.alerts.show("Added to shared queue",added.title,added,R.drawable.ic_list_music,null,null);
            }
        }
        Set<String> old=new HashSet<>(saved);
        boolean initial=status==null;
        readSet(saved,state.optJSONArray("saved"));
        readSet(pending,state.optJSONArray("saving"));
        readSet(failed,state.optJSONArray("saveFailed"));
        status=state;index=state.optInt("currentIndex");revision=state.optString("revision");
        queue.clear();queue.addAll(resolve(db,state));update(changed||availability);
        if(availability&&sheet==null&&a.expanded&&a.panel!=null&&a.panel.mode==2&&player.remote&&a.panel.upcoming!=null)
            a.panel.upcoming.redraw(false);
        if(a.settingsPanel!=null)a.settingsPanel.update();
        if(!initial&&saved.size()>count&&a.alerts.enabled("offlineNotices")){
            Song stored=null;
            for(Song item:db.hearts)if(saved.contains(item.video)&&!old.contains(item.video)){stored=item;break;}
            a.alerts.show("Saved on server",stored==null?"Available offline":stored.title,stored,R.drawable.ic_download,null,null);
        }
        if(player.remote && a.expanded && a.panel!=null)a.panel.volumeChanged();
        syncHearts();
        if(a.tab==2&&a.results!=null)a.updateDownloads();
        if(saved.size()>count)a.handler.postDelayed(()->{if(!a.isDestroyed())a.sync(false);},2600);
    }
    static List<Song> resolve(Store db,JSONObject state){
        if(state.has("tracks")){
            try{return Song.read(state.getJSONArray("tracks"));}catch(Exception e){android.util.Log.w("Room","Invalid speaker metadata");}
        }
        List<Song> songs=new ArrayList<>();JSONArray ids=state.optJSONArray("queue");
        if(ids==null)return songs;
        Map<String,Song> byID=new HashMap<>();for(Song s:db.files)byID.put(s.remote,s);
        for(int i=0;i<ids.length();i++){
            String id=ids.optString(i);
            Song song=byID.get(id);
            if(song==null){song=new Song("nd-"+id,"Library updating…","Home server","mp3",0);song.remote=id;}
            songs.add(song);
        }
        return songs;
    }
    void pause(){if(current()==null)pick();else send(Store.obj("action",playing()?"stop":"start"));}
    /** The card's button: on with what plays here, or what the home has */
    void press(){if(mine()!=null)player.room.select(0);else pause();}
    void enqueue(Song song){add(List.of(song),false);}
    void add(List<Song> input,boolean next){
        List<Song> songs=new ArrayList<>();
        for(Song item:input){
            Song s=db.live(item);
            if(player.room.homeCanPlay(s))songs.add(s);
        }
        if(songs.isEmpty()){a.toast(input.size()==1?"Only this phone has this song":"Only this phone has these songs");return;}
        player.room.sent(songs);
        send(Store.obj("action",next?"insert":"add","tracks",Song.array(songs)));
    }
    void pick(){new AddSongs(a,true,null);}
    void update(boolean rebuild){
        Song s=current();
        if(title!=null){
            Song mine=mine();
            title.setText(s==null||mine!=null?a.db.prefs.getString("homeName","Home speakers"):s.title);
            sub.setText(mine!=null?"Go on with “"+mine.title+"” there":s==null?"Shared queue  ·  Add songs":a.db.prefs.getString("homeName","Home server")+"  ·  "+(status.optBoolean("loading")?"Loading":playing()?"Playing":"Paused")+"  ·  "+queue.size()+" in queue");
            toggle.setImageResource(mine!=null?R.drawable.ic_play_fill:s==null?R.drawable.ic_plus:playing()?R.drawable.ic_pause_fill:R.drawable.ic_play_fill);
        }
        if(sheet==null||status==null)return;
        if(!editing){
            int level=(int)Math.round(100*status.optDouble("gain",1));
            gain.setProgress(level);volume.setText(level+"%");
            long pos=RoomClock.elapsed(status),dur=s==null?0:(long)(s.seconds*1000);
            seek.setMax(Math.max(1,(int)(dur/1000)));seek.setProgress((int)(pos/1000));
            time.setText(UI.time(pos)+"   /   "+UI.time(dur));
        }
        play.setImageResource(playing()?R.drawable.ic_pause_fill:R.drawable.ic_play_fill);
        now.setText(s==null?"Nothing queued":s.title);artist.setText(s==null?"Search for a song to begin":s.artist);
        saveButton.setVisibility(View.GONE);
        if(!rebuild)return;
        jacket.removeAllViews();
        if(s!=null)a.at(jacket,a.cover(s,14),0,0,110,110);
        if(list.getChildCount()==0)list.addView(new Upcoming(a,true),new LinearLayout.LayoutParams(-1,-2));
        else ((Upcoming)list.getChildAt(0)).redraw(false);
        if(a.expanded&&a.panel!=null&&a.panel.mode==2&&player.remote&&a.panel.upcoming!=null)
            a.panel.upcoming.redraw(false);
    }
    TextView now,artist;
    ImageView play;
    SeekBar slider(LinearLayout layout,boolean loudness){
        SeekBar bar=a.add(layout,new GlassSlider(a,loudness),layout.getOrientation()==0?0:-1,46);bar.setMax(100);
        bar.setOnSeekBarChangeListener(new SeekBar.OnSeekBarChangeListener(){
            int start;String rev;
            public void onStartTrackingTouch(SeekBar b){editing=true;start=index;rev=revision;}
            public void onProgressChanged(SeekBar b,int v,boolean user){if(user){if(loudness)volume.setText(v+"%");else time.setText(UI.time(v*1000L));}}
            public void onStopTrackingTouch(SeekBar b){
                editing=false;
                send(loudness?Store.obj("action","setGain","gain",b.getProgress()/100.):
                     Store.obj("action","skip","index",start,"expected",start,"revision",rev,"offset",b.getProgress()));
            }
        });return bar;
    }
    void open(){
        if(sheet!=null)return;
        sheet=new Dialog(a);sheet.requestWindowFeature(Window.FEATURE_NO_TITLE);
        LinearLayout shell=a.box(false);
        LinearLayout heading=a.add(shell,a.box(true),-1,72,16,0,16,0);
        a.gap(heading,58);a.add(heading,a.label(a.db.prefs.getString("homeName","Home speakers"),17,UI.WHITE),0,-1);
        TextView done=a.add(heading,a.tap(a.label("Done",15,UI.PINK),()->sheet.dismiss()),58,44);
        done.setBackground(UI.shape(0x20ffffff,a.dp(24),0x33ffffff));
        ScrollView sc=a.add(shell,new ScrollView(a),-1,0);a.scrollRate(sc);sc.setVerticalScrollBarEnabled(false);
        LinearLayout page=a.box(false);a.pad(page,17,14);sc.addView(page);
        if(player.route==1){
            TextView join=a.add(page,a.tap(a.label("Follow server in Now Playing",16,UI.PINK),()->{
                sheet.dismiss();player.room.followHome(0);a.render(false);
            }),-1,46);
            join.setBackground(UI.shape(0xff2b2b2e,a.dp(23),0));
        }
        LinearLayout l=a.add(page,a.box(false),-1,-2,0,18,0,0);
        l.setBackground(UI.shape(0xff2b2b2e,a.dp(27),0));a.pad(l,16,16);Design.continuous(l,a.dp(27),false);
        LinearLayout sleeve=a.add(l,a.box(true),-1,110);sleeve.setGravity(Gravity.CENTER);
        jacket=a.add(sleeve,new FrameLayout(a),110,110);
        a.gap(l,6);now=a.add(l,a.label("Loading…",19,UI.WHITE),-1,27);
        artist=a.add(l,a.label("",15,UI.GREY),-1,23);
        seek=slider(l,false);time=a.add(l,a.label("",12,UI.GREY),-1,18);
        LinearLayout controls=a.add(l,a.box(true),-1,74);controls.setGravity(Gravity.CENTER);
        a.add(controls,a.button("Previous",R.drawable.ic_skip_back_fill,UI.WHITE,11,()->send(Store.obj("action","previous"))),50,50);
        a.gap(controls,28);play=a.add(controls,a.button("Play or pause",R.drawable.ic_play_fill,UI.BLACK,16,this::pause),56,56);
        play.setBackground(UI.shape(UI.WHITE,a.dp(30),0));a.gap(controls,28);
        a.add(controls,a.button("Next",R.drawable.ic_skip_forward_fill,UI.WHITE,11,()->send(Store.obj("action","next"))),50,50);
        saveButton=a.add(page,a.tap(a.label("",15,UI.PINK),()->{if(current()!=null)saveOffline(current());}),-1,48,0,24,0,0);
        saveButton.setBackground(UI.shape(0xff2b2b2e,a.dp(24),0));
        LinearLayout levels=a.add(page,a.box(true),-1,51,0,20,0,0);
        a.pad(levels,14,0);levels.setBackground(UI.shape(0xff2b2b2e,a.dp(26),0));
        a.add(levels,a.icon(R.drawable.ic_quiet,UI.WHITE,0),17,18);a.gap(levels,7);
        gain=slider(levels,true);
        volume=a.add(levels,a.label("",13,UI.WHITE),46,-1);
        list=a.add(page,a.box(false),-1,-2,0,14,0,0);
        sheet.setContentView(shell);sheet.setOnDismissListener(d->{sheet=null;editing=false;});
        Window win=sheet.getWindow();win.setBackgroundDrawable(UI.shape(0xff1c1c1e,a.dp(34),0));win.setGravity(Gravity.BOTTOM);sheet.show();
        win.setLayout(a.dp(a.sw),a.dp(a.sh-Math.max(a.top,58)-a.bottom));update(true);send(Store.obj("action","status"));
    }
}
