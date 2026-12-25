package io.github.lucaperullo.musyca;

import android.os.SystemClock;
import org.json.JSONArray;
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
        last=null;contact=0;watching=false;cancel();
    }
    /** The home has just been joined, or found again */
    void connect(){
        if(closed||!playback.db.paired())return;
        request(Store.obj("action","status"),null);
        follow();
    }
    void follow(){
        if(closed||watching||!playback.db.paired()||(!visible&&!playback.remote&&moving==null))return;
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
                        if(playback.remote&&!putting){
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
    JSONObject read(JSONObject cmd)throws Exception{return read(cmd,0);}
    private JSONObject read(JSONObject cmd,int patience)throws Exception{
        long sent=now();
        JSONObject state=new JSONObject(playback.db.home("jukebox",cmd,null,patience));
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
    /** The home plays something right now */
    boolean plays(){return last!=null&&playback.db.online&&last.optBoolean("playing");}
    /** What this phone last sent there. Anything else that plays there is someone else's. */
    private final java.util.Set<String> mine=new java.util.HashSet<>();
    void sent(java.util.List<Song> songs){if(!others(last))for(Song s:songs)mine.add(s.key);}
    private boolean others(JSONObject state){
        JSONArray list=state==null?null:state.optJSONArray("tracks");JSONObject song=list==null?null:list.optJSONObject(state.optInt("currentIndex",-1));
        return state!=null&&state.optBoolean("playing")&&song!=null&&!mine.contains(song.optString("key"));
    }
    /** Picked music goes to the home. `then` hears null once it is there, or what went wrong. */
    void put(java.util.List<Song> picked,boolean between,java.util.function.Consumer<String> then){
        cancel();asking=putting=true;int turn=choice,era=playback.db.era;JSONObject before=last;
        String revision=before==null?"":before.optString("revision");
        playback.handler.postDelayed(()->{if(turn==choice&&asking)playback.tell("Asking "+playback.homeName()+"…",picked.get(0).title,null,R.drawable.ic_speaker,null,null);},1200);
        controls.execute(()->{
            JSONObject state=null;boolean refused=false;java.util.List<Song> list=new java.util.ArrayList<>(picked);
            for(int attempt=0;attempt<2&&state==null&&turn==choice;attempt++){
                try{state=read(Store.obj("action",between?"now":"set","tracks",Song.array(list)),5000);}
                catch(Store.Refused no){
                    refused=true;if(attempt>0)break;
                    // Its files may have changed since this phone last asked.
                    try{
                        java.util.Set<String> there=new java.util.HashSet<>();
                        for(Song s:Song.read(new JSONArray(playback.db.home("songs",null,null,5000))))there.add(s.remote);
                        list.removeIf(s->!s.online()&&!there.contains(s.remote));
                        if(list.isEmpty()||!list.get(0).equals(picked.get(0)))break;
                    }catch(Exception away){break;}
                }catch(Exception silent){
                    // No answer. It may have heard it all the same.
                    try{
                        JSONObject now=read(Store.obj("action","status"),2500),song=now.getJSONArray("tracks").optJSONObject(now.optInt("currentIndex",-1));
                        if(now.optBoolean("playing")&&!revision.equals(now.optString("revision"))&&song!=null&&list.get(0).key.equals(song.optString("key")))state=now;
                    }catch(Exception away){break;}
                }
            }
            JSONObject answer=state;boolean no=refused;
            playback.handler.post(()->{
                if(closed||turn!=choice||era!=playback.db.era)return;
                asking=putting=false;
                if(answer==null){then.accept(no?" can’t play it":" doesn’t answer");return;}
                boolean theirs=!between&&others(before);
                Moving back=null;
                if(theirs){back=new Moving(0,picked);back.other=Speakers.resolve(playback.db,before);back.index=before.optInt("currentIndex");back.at=elapsed(before);}
                if(!between)mine.clear();for(Song s:picked)mine.add(s.key);
                accept(answer);if(!playback.remote&&last!=null)apply(last);follow();
                then.accept(null);if(back!=null)offerUndo(back);
            });
        });
    }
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
    /** Where the music plays: 0 automatic, 1 this phone, 2 the home. What plays here or on the TV goes along. */
    void select(int route){
        if(route==1){
            boolean there=moving!=null;cancel();playback.leaveTV();
            // It was on its way: the home has the list already.
            if(there)request(Store.obj("action","stop"),null);
            // Taking the sound off the home goes on here with the same song.
            if(playback.remote){playback.playHere();return;}
            save(route);return;
        }
        if(asking||moving!=null)return;
        if(!playback.db.paired()||playback.remote||playback.song==null){playback.leaveTV();followHome(route);return;}
        handOver(route);
    }
    private void save(int route){playback.output(route,true);}
    /** The home as it is: what it plays is what this phone shows. */
    void followHome(int route){
        cancel();chosen=now()+6000;save(route);
        if(recent())apply(last);
        connect();
    }
    // ---- The home, chosen while music plays here: it goes on there at the same second
    private static final class Moving{
        final int route;final java.util.List<Song> items;
        /** What the home was playing until then, to give it back */
        java.util.List<Song> other=new java.util.ArrayList<>();int index;long at;
        /** The song that plays here, if its online version goes there instead */
        Song twin;
        Moving(int route,java.util.List<Song> items){this.route=route;this.items=items;}
    }
    /** The list is on its way. What the home says meanwhile changes nothing here. */
    private Moving moving;
    private boolean asking;
    /** Picked music is on its way there */
    private boolean putting;
    private int choice;
    private void cancel(){choice++;asking=putting=false;moving=null;}
    /** Another song was picked while the music was on its way: that one plays there. */
    void chose(){
        if(putting)cancel();
        if(moving==null)return;
        int route=moving.route;cancel();playback.leaveTV();chosen=now()+6000;save(route);
    }
    boolean homeCanPlay(Song s){return !s.remote.isEmpty()||s.online()&&!playback.db.localHostOnly();}
    private java.util.List<Song> items(){
        java.util.List<Song> items=new java.util.ArrayList<>();
        for(Song s:playback.queue.subList(Math.max(0,Math.min(playback.index,playback.queue.size())),playback.queue.size())){
            Song live=playback.db.live(s);
            if(homeCanPlay(live)&&items.size()<100)items.add(live);
        }
        return items;
    }
    private void handOver(int route){
        cancel();asking=true;int mine=choice,era=playback.db.era;String home=playback.homeName();
        ask(Store.obj("action","status"),mine,era,before->{
            asking=false;
            if(before==null){
                // The music stays here. "Automatic" is kept for when the home is back.
                if(route==0&&playback.tv==null)save(route);
                playback.problem("Can’t reach "+home,"Your music stays here");playback.changed();return;
            }
            Song song=playback.song;
            if(song==null||playback.remote){followHome(route);return;}
            if(homeCanPlay(playback.db.live(song))||playback.db.localHostOnly()){go(route,null,before);return;}
            // Only this phone has it: its online version goes there.
            asking=true;
            playback.online(song,other->{
                if(mine!=choice||closed)return;
                asking=false;
                if(song.equals(playback.song)&&!playback.remote)go(route,other,before);
            });
        });
    }
    private void go(int route,Song twin,JSONObject before){
        Song song=playback.song;String home=playback.homeName();
        java.util.List<Song> items=items();if(twin!=null)items.add(0,twin);
        if(items.size()>100)items.remove(100);
        if(playback.playing&&!items.isEmpty()){hand(route,items,twin==null?null:song,-1,before);return;}
        long at=!items.isEmpty()&&(twin!=null||items.get(0).equals(song))?playback.position():0;
        Playback.Source from=playback.source;
        playback.leaveTV();followHome(route);
        if(items.isEmpty())playback.tell("This song only plays here",home+" plays what you choose next",null,R.drawable.ic_speaker,null,null);
        else playback.tell(song.title,"Was paused here",song,0,"Play there",()->{playback.source=from;hand(route,items,null,at,before);});
    }
    /** `at` is where to begin, or -1: where it is by the time the home has sound */
    private void hand(int route,java.util.List<Song> items,Song twin,long at,JSONObject before){
        cancel();int mine=choice,era=playback.db.era;Moving m=moving=new Moving(route,items);m.twin=twin;
        if(others(before)){m.other=Speakers.resolve(playback.db,before);m.index=before.optInt("currentIndex");m.at=elapsed(before);}
        ask(Store.obj("action","set","tracks",Song.array(items)),mine,era,set->{
            if(set==null){cancel();playback.problem(playback.homeName()+" doesn’t answer","Your music stays here");return;}
            accept(set);
            if(at>=0||!playback.playing){arrive(at);return;}
            // YouTube can keep the home waiting. Until it has sound, the music goes on here.
            playback.tell("Moving to "+playback.homeName()+"…","It goes on here until then",null,R.drawable.ic_speaker,null,null);
            follow();await(mine,70);
        });
    }
    private void await(int mine,int left){
        if(mine!=choice||moving==null||closed)return;
        if(playback.song==null){cancel();request(Store.obj("action","stop"),null);return;}
        org.json.JSONArray list=last.optJSONArray("tracks");JSONObject first=list==null?null:list.optJSONObject(0);
        // Someone else chose something there.
        if(first!=null&&!moving.items.get(0).key.equals(first.optString("key"))){cancel();return;}
        if(left<=0||last.optBoolean("playing")&&!last.optBoolean("loading")){arrive(-1);return;}
        playback.handler.postDelayed(()->await(mine,left-1),400);
    }
    private void arrive(long at){
        // It went on here meanwhile.
        Moving m=moving;int place=playback.song==null?-1:playback.song.equals(m.twin)?0:m.items.indexOf(playback.song);
        long to=at>=0?at:place<0?0:playback.position()+(playback.playing&&!playback.loading?600:0);
        if(place<=0&&to<=1000){landed(m,at>=0,null);return;}
        ask(Store.obj("action","skip","index",Math.max(0,place),"offset",Math.round(to/1000.)),choice,playback.db.era,state->landed(m,at>=0,state));
    }
    private void landed(Moving m,boolean start,JSONObject state){
        boolean on=start||playback.playing;Playback.Source from=playback.source;
        chosen=now()+6000;save(m.route);playback.leaveTV();cancel();
        mine.clear();for(Song s:m.items)mine.add(s.key);
        if(state!=null)accept(state);
        if(!playback.remote&&last!=null)apply(last);
        playback.source=from;
        // It was paused here while it moved.
        if(!on)request(Store.obj("action","stop"),null);
        follow();playback.changed();
        offerUndo(m);
    }
    /** What someone else played there made room for this. One tap brings it back. */
    private void offerUndo(Moving m){
        if(m.index>=0&&m.index<m.other.size()&&!m.other.get(m.index).equals(m.items.get(0)))
            playback.tell("Playing on "+playback.homeName(),"Instead of "+m.other.get(m.index).title,null,R.drawable.ic_speaker,"Undo",()->giveBack(m));
    }
    /** The home gets back what it played, and the music from here goes on here. */
    private void giveBack(Moving m){
        select(1);returned(m,40);
    }
    private void returned(Moving m,int left){
        // The song may still be on its way from the home.
        if(playback.remote){if(left>0)playback.handler.postDelayed(()->returned(m,left-1),500);return;}
        int from=Math.max(0,Math.min(m.index,m.other.size()-100));
        request(Store.obj("action","set","tracks",Song.array(m.other.subList(from,Math.min(from+100,m.other.size())))),
            ()->request(Store.obj("action","skip","index",m.index-from,"offset",Math.round(m.at/1000.)),
                ()->playback.tell(playback.homeName()+" plays its music again","Yours goes on here",null,R.drawable.ic_speaker,null,null)));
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
        if(playback.route==1||playback.tv!=null||asking||moving!=null)return;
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
            playback.song=null;playback.queue=new java.util.ArrayList<>();playback.source=null;
            playback.remote=true;
        }
        playback.applyRemote(state);
    }
}
