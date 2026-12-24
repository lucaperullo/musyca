package io.github.lucaperullo.musyca;

import android.os.SystemClock;
import org.json.JSONObject;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

// One owner for requests, ordering, and playback time. A queue read is never a play command.
final class RoomClock {
    private final Playback playback;
    private final ExecutorService stream=Executors.newSingleThreadExecutor();
    private final ExecutorService controls=Executors.newSingleThreadExecutor();
    private JSONObject last;
    private long contact;
    private boolean watching,visible,closed;
    private final Runnable reconnect=this::follow;

    private final HomeDiscovery discovery;
    RoomClock(Playback p){
        playback=p;
        discovery=new HomeDiscovery(p,p.db.route);
    }
    /** Until when a choice of the home, just made, may take over what plays here */
    private long chosen;
    /** While the paired home is out of reach and the app is in front, it is looked for every few seconds. */
    private final Runnable search=new Runnable(){public void run(){
        if(closed||!visible)return;
        if(playback.db.paired()&&!playback.db.online)playback.nearby.look();
        playback.handler.postDelayed(this,8000);
    }};
    static long now(){return SystemClock.elapsedRealtime();}
    boolean recent(){return last!=null&&now()-contact<8500;}
    void close(){
        discovery.stop();playback.nearby.stop();
        closed=true;stream.shutdownNow();controls.shutdownNow();
        playback.handler.removeCallbacks(reconnect);playback.handler.removeCallbacks(search);
    }
    void visible(boolean value){
        visible=value;
        playback.handler.removeCallbacks(search);
        if(value)playback.handler.postDelayed(search,8000);
        if(!value){discovery.stop();playback.nearby.stop();return;}
        playback.nearby.start();
        if(playback.db.paired()&&!playback.db.custom())discovery.search();
        if(recent()&&playback.speakerListener!=null)playback.speakerListener.accept(last);
        if(playback.db.paired()){
            request(Store.obj("action","status"),null);
            follow();
        }
    }
    /** The home was forgotten: nothing more is asked of it, and nothing it still says counts. */
    void forget(){
        discovery.stop();playback.handler.removeCallbacks(reconnect);
        last=null;contact=0;watching=false;
    }
    /** The home has just been joined, or found again */
    void connect(){
        if(closed||!playback.db.paired())return;
        request(Store.obj("action","status"),null);
        follow();
    }
    void follow(){
        if(closed||watching||!playback.db.paired()||(!visible&&!playback.remote))return;
        watching=true;
        JSONObject watch=Store.obj("action","follow","sequence",last==null?-1:last.optLong("sequence",-1),
            "playing",last!=null&&last.optBoolean("playing"));
        if(playback.hearts.version>=0)Store.put(watch,"heartVersion",playback.hearts.watchVersion());
        int era=playback.db.era;
        stream.execute(()->{
            try{
                JSONObject state=read(watch);
                playback.handler.post(()->{
                    if(era!=playback.db.era)return;
                    watching=false;
                    if(closed)return;
                    accept(state);
                    playback.handler.postDelayed(reconnect,30);
                });
            }catch(Exception e){
                playback.handler.post(()->{
                    if(era!=playback.db.era)return;
                    watching=false;
                    if(closed)return;
                    if(visible&&!playback.db.custom())discovery.search();
                    if(!recent()){
                        boolean was=playback.db.online;
                        playback.db.online=false;
                        if(playback.remote){
                            // Where it was when last heard of
                            long at=Math.round(last.optDouble("position",0)*1000)
                                +(last.optBoolean("playing")&&!last.optBoolean("loading")?Math.max(0,contact-last.optLong("_anchor",contact)):0);
                            playback.lose(at);
                        }
                        if(was){
                            playback.changed();
                            playback.handler.removeCallbacks(search);playback.handler.post(search);
                        }
                    }
                    playback.handler.postDelayed(reconnect,1200);
                });
            }
        });
    }
    JSONObject read(JSONObject cmd)throws Exception{
        long sent=now();
        JSONObject state=new JSONObject(playback.db.home("jukebox",cmd,null));
        long received=now();
        long delay=Math.max(0,received-sent-Math.round(state.optDouble("processingMs",0)));
        state.put("_anchor",received-Math.min(150,delay/2));
        return state;
    }
    static long elapsed(JSONObject s){
        long base=Math.round(s.optDouble("position",0)*1000);
        if(s.optBoolean("playing")&&!s.optBoolean("loading"))
            base+=Math.max(0,now()-s.optLong("_anchor",now()));
        return base;
    }
    boolean queued(){return last!=null&&playback.db.online&&last.optJSONArray("queue")!=null&&last.optJSONArray("queue").length()>0;}
    void request(JSONObject cmd,Runnable success){
        if(closed||!playback.db.paired())return;
        int era=playback.db.era;
        controls.execute(()->{
            try{
                JSONObject state=read(cmd);
                playback.handler.post(()->{
                    if(closed||era!=playback.db.era)return;
                    accept(state);
                    if(success!=null)success.run();
                });
            }catch(Exception e){
                playback.handler.post(()->{
                    if(closed||era!=playback.db.era||"status".equals(cmd.optString("action")))return;
                    if(recent())apply(last);
                    playback.toast("Check your connection or refresh the shared queue.");
                    request(Store.obj("action","status"),null);
                });
            }
        });
    }
    void accept(JSONObject state){
        if(closed)return;
        playback.hearts.observe(state);
        if(last!=null){
            long seq=state.optLong("sequence"),prior=last.optLong("sequence");
            if(seq<prior||seq==prior&&state.optLong("sampleUs")<last.optLong("sampleUs"))return;
        }
        last=state;
        contact=now();
        boolean justConnected=!playback.db.online;
        playback.db.online=true;
        playback.hearts.flush();
        if(playback.speakerListener!=null)playback.speakerListener.accept(state);
        apply(state);
        if(justConnected)playback.changed();
    }
    void select(int route){
        playback.leaveTV();
        choice++;handing=false;
        if(route!=1)chosen=now()+6000;
        // Taking the sound off the home goes on here with the same song.
        if(route==1&&playback.remote){playback.playHere();return;}
        playback.route=route;
        playback.db.prefs.edit().putInt("route",route).apply();
        if(route==1)return;
        if(playback.playing&&!playback.remote&&playback.song!=null&&playback.db.paired()){handOver();return;}
        if(recent())apply(last);
        if(playback.db.paired())request(Store.obj("action","status"),null);
    }
    /** A handover under way: what the home says meanwhile changes nothing here */
    private boolean handing;
    private int choice;
    private boolean homeCanPlay(Song s){return !s.remote.isEmpty()||s.online()&&!playback.db.localHostOnly();}
    /** The home, chosen while this phone plays: a silent home takes the music over at the same second. */
    private void handOver(){
        Song song=playback.song;
        java.util.List<Song> items=new java.util.ArrayList<>();
        for(Song s:playback.queue.subList(Math.max(0,Math.min(playback.index,playback.queue.size())),playback.queue.size())){
            Song live=playback.db.live(s);
            if(homeCanPlay(live)&&items.size()<100)items.add(live);
        }
        handing=true;int mine=choice,era=playback.db.era;
        ask(Store.obj("action","status"),mine,era,state->{
            // Others are listening there, this song only plays here, or it isn't playing any more.
            if(state==null||state.optBoolean("playing")||!playback.playing||playback.remote||!song.equals(playback.song)
                    ||items.isEmpty()||!items.get(0).equals(song)){follow(state);return;}
            ask(Store.obj("action","set","tracks",Song.array(items)),mine,era,set->{
                if(set==null){handing=false;playback.toast("Check your connection or refresh the shared queue.");return;}
                long at=playback.position();
                chosen=now()+6000;follow(set);
                if(at>1000)request(Store.obj("action","skip","index",0,"expected",0,"offset",at/1000),null);
            });
        });
    }
    /** Follows the home as it is, from this answer on */
    private void follow(JSONObject state){
        handing=false;
        if(state!=null)accept(state);
        if(recent())apply(last);
        follow();
    }
    /** One request of a handover. It hears null when the home didn't answer, and nothing once the choice changed. */
    private void ask(JSONObject cmd,int mine,int era,java.util.function.Consumer<JSONObject> then){
        controls.execute(()->{
            JSONObject state=null;
            try{state=read(cmd);}catch(Exception unreachable){}
            JSONObject answer=state;
            playback.handler.post(()->{if(!closed&&mine==choice&&era==playback.db.era)then.accept(answer);});
        });
    }
    private void apply(JSONObject state){
        if(playback.route==1||playback.tv!=null||handing)return;
        boolean populated=state.optJSONArray("queue")!=null&&state.optJSONArray("queue").length()>0;
        if(!populated){
            if(playback.remote)playback.stopMusic();
            return;
        }
        if(!playback.remote){
            if(!visible&&now()>chosen)return;
            // A home that comes into reach takes no song away that plays here. One that is only paused gives way.
            if(playback.playing&&playback.song!=null&&now()>chosen){playback.stayHere();return;}
            playback.notePlay();
            playback.release();
            playback.getSystemService(android.media.AudioManager.class).abandonAudioFocusRequest(playback.focus);
            playback.sleepEnd=playback.resume=false;
            playback.sleepAt=0;playback.loopA=playback.loopB=-1;
            playback.song=null;playback.queue.clear();
            playback.remote=true;
        }
        playback.applyRemote(state);
    }
}
