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
    static long now(){return SystemClock.elapsedRealtime();}
    boolean recent(){return last!=null&&now()-contact<8500;}
    void close(){
        discovery.stop();
        closed=true;stream.shutdownNow();controls.shutdownNow();
        playback.handler.removeCallbacks(reconnect);
    }
    void visible(boolean value){
        visible=value;
        if(!value){discovery.stop();return;}
        if(playback.db.paired()&&!playback.db.custom())discovery.search();
        if(recent()&&playback.speakerListener!=null)playback.speakerListener.accept(last);
        if(playback.db.paired()){
            request(Store.obj("action","status"),null);
            follow();
        }
    }
    void follow(){
        if(closed||watching||!playback.db.paired()||(!visible&&!playback.remote))return;
        watching=true;
        JSONObject watch=Store.obj("action","follow","sequence",last==null?-1:last.optLong("sequence",-1),
            "playing",last!=null&&last.optBoolean("playing"));
        if(playback.hearts.version>=0)Store.put(watch,"heartVersion",playback.hearts.watchVersion());
        stream.execute(()->{
            try{
                JSONObject state=read(watch);
                playback.handler.post(()->{
                    watching=false;
                    if(closed)return;
                    accept(state);
                    playback.handler.postDelayed(reconnect,30);
                });
            }catch(Exception e){
                playback.handler.post(()->{
                    watching=false;
                    if(closed)return;
                    if(visible&&!playback.db.custom())discovery.search();
                    if(!recent()&&playback.remote){
                        playback.db.online=false;
                        playback.stopMusic();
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
    void request(JSONObject cmd,Runnable success){
        if(closed)return;
        controls.execute(()->{
            try{
                JSONObject state=read(cmd);
                playback.handler.post(()->{
                    if(closed)return;
                    accept(state);
                    if(success!=null)success.run();
                });
            }catch(Exception e){
                playback.handler.post(()->{
                    if(closed||"status".equals(cmd.optString("action")))return;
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
        playback.route=route;
        playback.db.prefs.edit().putInt("route",route).apply();
        if(route==1){
            if(playback.remote)playback.stopMusic();
            return;
        }
        if(recent())apply(last);
        if(playback.db.paired())request(Store.obj("action","status"),null);
    }
    private void apply(JSONObject state){
        if(playback.route==1||playback.tv!=null)return;
        boolean populated=state.optJSONArray("queue")!=null&&state.optJSONArray("queue").length()>0;
        if(!populated){
            if(playback.remote)playback.stopMusic();
            return;
        }
        if(!playback.remote){
            if(!visible)return;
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
