package io.github.lucaperullo.musyca;

import android.app.*;
import android.content.*;
import android.media.*;
import android.media.session.*;
import android.os.*;

import java.util.*;
import org.json.*;

public class Playback extends Service {
    final Handler handler=new Handler(Looper.getMainLooper());
    final class Link extends Binder { Playback player(){return Playback.this;} }
    final Link binder=new Link();
    public IBinder onBind(Intent intent){return binder;}
    ListenHere listen; Trip trip;
    MediaSession session;
    AudioFocusRequest focus;
    OwnSong local;
    Store db;
    RoomClock room;
    HeartSync hearts;
    Runnable notifyUI;
    java.util.function.Consumer<JSONObject> speakerListener;
    Song song;
    List<Song> queue=new ArrayList<>();
    volatile long token=SystemClock.elapsedRealtime();
    boolean playing,loading,failed,ready,resume,sleepEnd,remote;
    long pos,stamp,duration,sleepAt;
    int index,repeat,route;
    volatile Lyrics lyrics;
    String lyricNote="";
    long loopA=-1,loopB=-1;
    static AudioAttributes attributes(){return new AudioAttributes.Builder().setUsage(1).setContentType(2).build();}
    void changed(){if(notifyUI!=null)notifyUI.run();}
    /** YouTube makes this song wait, long enough to say so */
    boolean waiting;
    /** Songs passed over one after another */
    int refused;
    /** The song that someone picked. It isn't passed over when it doesn't play. */
    String chosen="";
    /** What was tried for the song `tried`: how often, and which uploads YouTube refused */
    int tries;String tried="";final Set<String> turnedDown=new HashSet<>();
    /** Between two attempts: the song is still wanted, and goes on at `heldAt` */
    boolean held;long heldAt;
    /** Where the next song starts, and where this one goes on once it plays */
    long startAt,resumeAt;String startKey="";
    String asked="";long askedAt,notedAt;
    /** Finds more songs when the queue runs low */
    interface Source{void more(java.util.function.Consumer<List<Song>> done);}
    Source source;
    boolean refilling;
    /** The line under the title: who it is by, or what it waits for */
    // What is heard here is written down once the song ends or is left.
    long heard,heardAt;
    void notePlay(){
        if(song!=null&&!remote)db.played(song,heard,duration);
        heard=0;
    }
    String byline(){return song==null?"":remote?loading?"Buffering…":song.artist:advert?"Advert on the TV":waiting&&loading?"Waiting for YouTube…":song.artist;}
    java.util.function.Consumer<String> alert;
    void toast(String s){if(alert!=null)alert.accept(s);}
    java.util.function.BiConsumer<String,String> warn;
    void problem(String title,String detail){if(warn!=null)warn.accept(title,detail);}
    /** A notice, with something to do about it */
    interface Notice{void show(String title,String detail,Song cover,int icon,String action,Runnable run);}
    Notice notice;
    void tell(String title,String detail,Song cover,int icon,String action,Runnable run){if(notice!=null)notice.show(title,detail,cover,icon,action,run);}
    String homeName(){return db.prefs.getString("homeName",Edition.HOME);}
    public void onCreate(){
        super.onCreate();Singer.begin(this);db=new Store(this);listen=new ListenHere(db);trip=new Trip(db);recallOutput();hearts=new HeartSync(this);
        nearby=new Nearby(this,handler,this::sighted);room=new RoomClock(this);
        getSystemService(NotificationManager.class).createNotificationChannel(new NotificationChannel("music","Playback",2));
        session=new MediaSession(this,"Musyca");session.setCallback(new MediaSession.Callback(){
            public void onPlay(){if(!playing)toggle();}
            public void onPause(){if(playing)toggle();}
            public void onStop(){stopMusic();}
            public void onSkipToNext(){skip(1);}
            public void onSkipToPrevious(){previous();}
            public void onSeekTo(long ms){seek(ms);}
        });
        focus=new AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN).setAudioAttributes(attributes()).setWillPauseWhenDucked(false).setOnAudioFocusChangeListener(change->{
            if(remote||tv!=null||change==AudioManager.AUDIOFOCUS_LOSS_TRANSIENT_CAN_DUCK)return;
            if(change==AudioManager.AUDIOFOCUS_LOSS){
                resume=false;
                if(playing)toggle();
            }else if(change==AudioManager.AUDIOFOCUS_LOSS_TRANSIENT&&playing){
                toggle();resume=true;
            }else if(change==AudioManager.AUDIOFOCUS_GAIN&&resume&&!playing){
                resume=false;toggle();
            }
        }).build();
        IntentFilter filter=new IntentFilter(AudioManager.ACTION_AUDIO_BECOMING_NOISY);
        if(Build.VERSION.SDK_INT>=33)registerReceiver(noisy,filter,RECEIVER_NOT_EXPORTED);else registerReceiver(noisy,filter);
        handler.post(tick);
    }
    final BroadcastReceiver noisy=new BroadcastReceiver(){public void onReceive(Context c,Intent i){if(playing&&!remote&&tv==null)toggle();}};
    public int onStartCommand(Intent intent,int flags,int id){
        if(intent!=null&&song!=null&&intent.getAction()!=null)switch(intent.getAction()){
            case "toggle":toggle();break;case "next":skip(1);break;case "prev":previous();break;case "stop":stopMusic();break;
        }
        return START_NOT_STICKY;
    }
    public void onDestroy(){
        noteEpisode(false);notePlay();if(hand!=null)hand.close();
        listen.join(false);hearts.close();room.close();handler.removeCallbacksAndMessages(null);unregisterReceiver(noisy);release();session.release();
        if(Engine.owner==this)Engine.owner=null;
        getSystemService(AudioManager.class).abandonAudioFocusRequest(focus);super.onDestroy();
    }
    PendingIntent action(String s){
        return PendingIntent.getService(this,0,new Intent(this,Playback.class).setAction(s),PendingIntent.FLAG_IMMUTABLE);
    }
    void publish(){
        if(song==null)return;
        session.setActive(true);
        session.setMetadata(new MediaMetadata.Builder().putString(MediaMetadata.METADATA_KEY_TITLE,song.title)
            .putString(MediaMetadata.METADATA_KEY_ARTIST,song.artist).putLong(MediaMetadata.METADATA_KEY_DURATION,duration).build());
        session.setPlaybackState(new PlaybackState.Builder().setActions(PlaybackState.ACTION_SEEK_TO|PlaybackState.ACTION_PLAY_PAUSE|PlaybackState.ACTION_PLAY|PlaybackState.ACTION_PAUSE|PlaybackState.ACTION_SKIP_TO_NEXT|PlaybackState.ACTION_SKIP_TO_PREVIOUS|PlaybackState.ACTION_STOP)
            .setState(loading?6:playing?3:2,position(),playing&&!loading?1:0).build());
        Notification note=new Notification.Builder(this,"music").setSmallIcon(R.drawable.ic_music_2).setContentTitle(song.title)
            .setContentText(song.artist).setOnlyAlertOnce(true).setOngoing(playing)
            .setContentIntent(PendingIntent.getActivity(this,0,new Intent(this,Main.class),PendingIntent.FLAG_IMMUTABLE))
            .setDeleteIntent(action("stop"))
            .addAction(R.drawable.ic_skip_back_fill,"Previous",action("prev"))
            .addAction(playing?R.drawable.ic_pause_fill:R.drawable.ic_play_fill,playing?"Pause":"Play",action("toggle"))
            .addAction(R.drawable.ic_skip_forward_fill,"Next",action("next"))
            .setStyle(new Notification.MediaStyle().setMediaSession(session.getSessionToken()).setShowActionsInCompactView(0,1,2)).build();
        startForeground(23,note);changed();
    }
    void clock(long ms){pos=ms;stamp=SystemClock.elapsedRealtime();}
    long position(){
        long p=pos+(playing&&!loading?SystemClock.elapsedRealtime()-stamp:0);
        return duration>0?Math.min(duration,p):p;
    }
    void release(){
        long old=token++;
        if(local!=null){local.release();local=null;}
        if(!remote&&tv==null&&song!=null&&song.online())Engine.command(old,0,0);
        remote=ready=playing=loading=waiting=advert=held=false;
    }
    void stopMusic(){noteEpisode(false);notePlay();source=null;leaveTV();startAt=0;listen.join(false);release();song=null;session.setActive(false);getSystemService(AudioManager.class).abandonAudioFocusRequest(focus);stopForeground(STOP_FOREGROUND_REMOVE);stopSelf();changed();}
    long roomSequence;
    String roomRevision="";
    /** Someone picked this song. `alone`: the list only surrounds it, as search results do. */
    void play(List<Song> items,int start,boolean alone){
        if(items.isEmpty()||start<0||start>=items.size())return;
        picked(items.get(start));start(items,start,alone);
    }
    /** A whole list. Its first songs are passed over if they don't play. */
    void playAll(List<Song> items){if(items.isEmpty())return;picked(null);start(items,0,false);}
    /** To a song of the queue that is here, or to the same one again */
    void jump(int to){if(to>=0&&to<queue.size()){picked(queue.get(to));load(queue,to,Place.HERE);}}

    // ---- Where it plays
    private final OutputChoice choice=new OutputChoice();
    private long savedHeard;
    /** 0 automatic, 1 this phone, 2 the home */
    void output(int route,boolean byHand){
        this.route=route;choice.byHand=route==1&&byHand;
        db.prefs.edit().putInt("route",route).putBoolean("routeByHand",choice.byHand).apply();
    }
    /** This phone stays the output over a restart only while the choice is fresh. */
    private void recallOutput(){
        route=db.prefs.getInt("route",0);choice.byHand=db.prefs.getBoolean("routeByHand",false);
        savedHeard=choice.heard=db.prefs.getLong("heardHere",0);
        if(route==1&&!(choice.byHand&&choice.fresh(System.currentTimeMillis())))route=0;
    }
    private void hearing(){
        choice.heard=System.currentTimeMillis();
        if(choice.heard-savedHeard>60000){savedHeard=choice.heard;db.prefs.edit().putLong("heardHere",savedHeard).apply();}
    }
    /** Headphones or a car */
    private boolean personal(){
        for(android.media.AudioDeviceInfo d:getSystemService(AudioManager.class).getDevices(AudioManager.GET_DEVICES_OUTPUTS))switch(d.getType()){
            case android.media.AudioDeviceInfo.TYPE_WIRED_HEADPHONES:case android.media.AudioDeviceInfo.TYPE_WIRED_HEADSET:
            case android.media.AudioDeviceInfo.TYPE_USB_HEADSET:case android.media.AudioDeviceInfo.TYPE_BLUETOOTH_A2DP:
            case android.media.AudioDeviceInfo.TYPE_BLE_HEADSET:return true;
            default:
        }
        return false;
    }
    /** The home gets a song on its own, between those it plays, or the list instead of what it had. */
    private enum Place{HERE,HOME,BETWEEN}
    private long turn;
    private void start(List<Song> items,int at,boolean alone){
        long mine=++turn;boolean was=route==1;
        if(tv!=null||!choice.goesHome(was,db.online,room.plays(),playing&&!remote,personal(),System.currentTimeMillis())){load(items,at,Place.HERE);return;}
        List<Song> live=new ArrayList<>();for(Song s:items)live.add(db.live(s));
        Song wanted=live.get(at);
        if(room.homeCanPlay(wanted)){startThere(live,at,alone,was,items);return;}
        if(db.localHostOnly()){load(items,at,Place.HERE);return;}
        // Only this phone has it: its online version goes to the home.
        online(wanted,other->{
            if(mine!=turn)return;
            if(other==null){load(items,at,Place.HERE);return;}
            live.set(at,other);startThere(live,at,alone,was,items);
        });
    }
    /** What the home can't play is left out. If it doesn't answer, the music plays here. */
    private void startThere(List<Song> live,int at,boolean alone,boolean was,List<Song> all){
        List<Song> list=new ArrayList<>();
        for(Song s:live.subList(at,live.size()))if(list.size()<100&&room.homeCanPlay(s))list.add(s);
        boolean between=alone&&room.plays();if(between)list=new ArrayList<>(list.subList(0,1));
        List<Song> sent=list;Source from=source;
        if(was)output(0,false);
        load(sent,0,between?Place.BETWEEN:Place.HOME);
        room.put(sent,between,fault->{
            if(fault==null){
                if(was)tell("Playing on "+homeName(),sent.get(0).title,sent.get(0),0,"Play here",this::playHere);
                return;
            }
            output(1,false);source=from;load(all,at,Place.HERE);
            tell(homeName()+fault,"It plays here for now",null,R.drawable.ic_triangle_alert,"Try there",()->room.select(0));
        });
    }
    private void picked(Song s){chosen=s==null?"":s.key;tried="";refused=0;room.chose();}
    /** A song's turn, whether it was picked or came by itself */
    private void load(List<Song> items,int start,Place place){
        if(items.isEmpty()||start<0||start>=items.size())return;
        if(tv!=null){
            Song first=items.get(start);
            if(!first.online()){toast("Your own files play only here");return;}
            items=new ArrayList<>(items);items.removeIf(s->!s.online());start=items.indexOf(first);
        }
        noteEpisode(false);
        // The same song going on where it was isn't another play of it.
        if(!(startAt>0&&items.get(start).equals(song)))notePlay();
        release();queue=new ArrayList<>();for(Song s:items)queue.add(db.live(s));index=start;song=queue.get(start);
        if(!tried.equals(song.key)){tries=0;turnedDown.clear();tried=song.key;}
        long t=token;Song selection=song;
        lyrics=null;lyricNote="Looking for lyrics…";loopA=loopB=-1;duration=(long)(song.seconds*1000);
        loading=playing=true;failed=false;resume=false;
        resumeAt=startAt>0&&startKey.equals(song.key)?startAt:episodeAt(song);startAt=0;clock(resumeAt);
        db.recent.remove(song);db.recent.add(0,song);if(db.recent.size()>30)db.recent.remove(30);db.save();
        remote=tv==null&&place!=Place.HERE;
        // It plays here while the home has a queue: the output is this phone now, or that queue would take over.
        if(tv==null&&!remote&&route!=1&&room.queued())output(1,false);
        startForegroundService(new Intent(this,Playback.class));publish();
        if(!remote)listen.join(false);
        if(!remote&&getSystemService(AudioManager.class).requestAudioFocus(focus)!=AudioManager.AUDIOFOCUS_REQUEST_GRANTED){fail("Audio focus unavailable");return;}
        if(tv!=null)cast();
        // room.put sends it there
        else if(remote){}
        else if(db.file(song).isFile())localPlay();
        else if(song.online())Engine.play(this,t,song.video);
        else fetch(selection,t);
        loadLyrics();
        handler.postDelayed(()->{if(t==token&&!remote&&loading){waiting=true;changed();}},3000);
        handler.postDelayed(()->{if(t==token&&!remote&&tv==null&&loading){tries=3;refuse("","");}},55000);
        refill();
    }
    // ---- Songs that only the home has
    private final Map<String,Song> standIns=new java.util.concurrent.ConcurrentHashMap<>();
    private boolean toldStandIn;
    /** The online version of a song that only the home has, null if there is none. Without the catalogue it throws. */
    private Song standIn(Song wanted)throws Exception{
        Song known=standIns.get(wanted.key);if(known!=null)return known;
        List<Song> found=Catalog.request(StandIn.query(wanted),null);
        // Now and then the first answer is empty.
        if(found.isEmpty())found=Catalog.request(StandIn.query(wanted),null);
        Song other=StandIn.pick(wanted,found);if(other!=null)standIns.put(wanted.key,other);
        return other;
    }
    /** The online version of a song, or null */
    void online(Song wanted,java.util.function.Consumer<Song> then){
        Store.io.execute(()->{
            Song found=null;try{found=standIn(wanted);}catch(Exception away){android.util.Log.w("Playback","The catalogue is out of reach");}
            Song other=found;handler.post(()->then.accept(other));
        });
    }
    /** From the home if it is there, or else its online version is taken. */
    private void fetch(Song wanted,long t){
        boolean home=db.online&&!wanted.remote.isEmpty();
        Store.io.execute(()->{
            boolean got=false;Song other=null;
            if(home)try{db.home("download",null,wanted);got=true;}catch(Exception e){android.util.Log.w("Playback","The home didn’t send the song");}
            if(!got)try{other=standIn(wanted);}catch(Exception e){android.util.Log.w("Playback","The catalogue is out of reach");}
            boolean here=got;Song instead=other;
            handler.post(()->{
                if(t!=token||!wanted.equals(song))return;
                if(!playing){
                    // Paused meanwhile: play asks again, and then it is at hand.
                    startAt=Math.max(1,resumeAt);startKey=song.key;loading=waiting=false;publish();
                }else if(here)localPlay();
                else if(instead!=null){
                    swap(instead,resumeAt);
                    if(!toldStandIn){toldStandIn=true;tell("Playing it from YouTube Music","Your own copy is at home",instead,0,null,null);}
                }else giveUp("“"+wanted.title+"” is only at home",db.online?"It can’t be fetched right now.":"Connect to your home Wi-Fi to play it.",true);
            });
        });
    }
    /** The same recording from somewhere else, in this song's place */
    private void swap(Song other,long at){
        if(chosen.equals(song.key))chosen=other.key;
        db.recent.remove(song);queue.set(index,other);
        tried=other.key;tries=0;
        if(at>1000){startAt=at;startKey=other.key;}
        load(queue,index,Place.HERE);
    }

    /** Disliked songs go, and the one that plays gives way to the next. */
    void leaveOut(java.util.function.Predicate<Song> goes){
        if(song==null||queue.isEmpty()||index>=queue.size())return;
        boolean gone=goes.test(song);
        if(remote){if(gone)control(Store.obj("action",index+1<queue.size()?"next":"stop"));return;}
        List<Song> kept=new ArrayList<>(queue.subList(0,index)),later=new ArrayList<>(queue.subList(index+1,queue.size()));
        later.removeIf(goes);
        if(!gone){kept.add(song);kept.addAll(later);if(kept.size()<queue.size()){queue=kept;changed();}return;}
        if(later.isEmpty()){stopMusic();return;}
        kept.addAll(later);
        if(playing)load(kept,index,Place.HERE);else{int at=index;notePlay();release();settle(kept,at,0);}
    }
    /** A list put here without playing: play starts it at that second. */
    private void settle(List<Song> list,int at,long ms){
        queue=list;index=at;song=list.get(at);duration=(long)(song.seconds*1000);startAt=Math.max(1,ms);startKey=song.key;
        failed=false;loopA=loopB=-1;clock(startAt);lyricNote="Looking for lyrics…";loadLyrics();publish();
    }

    /** The music goes on: when the queue runs low, its source finds more. */
    void refill(){
        Source from=source;
        if(from==null||refilling||queue.size()-index>4)return;
        refilling=true;
        from.more(more->{
            refilling=false;
            if(source!=from||more.isEmpty())return;
            List<Song> fresh=new ArrayList<>();
            for(Song s:more)if(!queue.contains(s)&&!fresh.contains(s)&&!db.unwelcome(s))fresh.add(s);
            if(fresh.isEmpty())return;
            if(remote){room.sent(fresh);control(Store.obj("action","add","tracks",Song.array(fresh)));return;}
            // It had already come to its end while more was on its way.
            boolean over=song!=null&&!playing&&!failed&&duration>0&&position()>=duration-50;
            for(Song s:fresh)add(s);
            if(over)skip(1);else changed();
        });
    }
    /** To the end of the queue, on the TV as well */
    void add(Song s){
        if(tv!=null&&!s.online()){toast("Your own files play only here");return;}
        queue.add(s);if(hand!=null)hand.add(s.video);
    }
    /** Asks for the next two songs while this one plays */
    void ahead(){
        if(remote||tv!=null||loading||!playing||repeat==2||song==null||position()<4000)return;
        List<Song> next=new ArrayList<>();StringBuilder names=new StringBuilder(song.key);
        for(int step=1;step<=2;step++){
            int i=index+step;Song s=i<queue.size()?queue.get(i):repeat==1&&!queue.isEmpty()?queue.get(i%queue.size()):null;
            if(s!=null&&!s.equals(song)&&!next.contains(s)&&!db.file(s).isFile()){next.add(s);names.append('>').append(s.key);}
        }
        if(next.isEmpty())return;
        long now=SystemClock.elapsedRealtime();String pair=names.toString();
        if(pair.equals(asked)&&(duration-position()>50000||now-askedAt<150000))return;
        asked=pair;askedAt=now;
        for(Song s:next)if(s.online())Engine.ahead(this,s.video);else getReady(s);
    }
    /** A song that only the home has gets its online version before its turn, when the home is away. */
    private void getReady(Song s){
        if(db.online)return;
        Store.io.execute(()->{
            Song found;try{found=standIn(s);}catch(Exception away){return;}
            if(found!=null)handler.post(()->{
                int i=queue.indexOf(s);
                if(remote||tv!=null||i<=index||queue.contains(found))return;
                queue.set(i,found);Engine.ahead(this,found.video);changed();
            });
        });
    }

    // Episodes go on where they were left
    long episodeAt(Song s){
        if(!s.podcast)return 0;
        try{return new JSONObject(db.prefs.getString("episodes","{}")).optLong(s.video);}catch(org.json.JSONException e){return 0;}
    }
    void noteEpisode(boolean done){
        if(song==null||!song.podcast||remote||loading&&!done)return;
        notedAt=SystemClock.elapsedRealtime();long at=position();
        try{
            JSONObject all=new JSONObject(db.prefs.getString("episodes","{}"));all.remove(song.video);
            if(!done&&at>30000&&duration>0&&at<duration*.95)all.put(song.video,at);
            while(all.length()>200)all.remove(all.keys().next());
            db.prefs.edit().putString("episodes",all.toString()).apply();
        }catch(org.json.JSONException ignored){}
    }

    // ---- Homes in this Wi-Fi
    Nearby nearby;
    /** The home being joined */
    Nearby.Home joining;
    boolean offered,making,fetching;
    Runnable homesChanged,homeReached,madeChanged;
    /** Joined: whether music was playing here */
    java.util.function.Consumer<Boolean> joinedHome;
    /** The home wants its code first; the text says what was wrong with the last one */
    java.util.function.BiConsumer<Nearby.Home,String> asksCode;
    /** The sound was taken off the home while it played */
    Runnable tookHere;

    /** Homes that can be joined: none once this device has one */
    List<Nearby.Home> near(){return db.paired()?new ArrayList<>():nearby.homes();}
    private void sighted(){
        if(db.paired()){
            String mine=db.pinnedId();
            for(Nearby.Home home:nearby.homes())if(home.id.equals(mine)){reach(home);break;}
        }
        if(homesChanged!=null)homesChanged.run();
    }
    /** The paired home says where it is: use that address, and connect at once. */
    private void reach(Nearby.Home home){
        boolean moved=false;
        if(db.custom()){
            moved=!home.host.equals(db.host)||home.port!=db.prefs.getInt("homePort",4533);
            if(moved)db.moved(home.host,home.port);
        }else db.route.found(home.host);
        if(moved||!db.online){room.connect();if(homeReached!=null)homeReached.run();}
    }
    void join(Nearby.Home home,String typed){
        if(joining!=null||db.paired())return;
        joining=home;if(homesChanged!=null)homesChanged.run();
        JSONObject guest=Store.obj("device",db.device(),"name",db.deviceName());
        if(typed!=null)Store.put(guest,"code",typed);
        String body=guest.toString();
        new Thread(()->{
            String code=null,fault=null;boolean asks=false;
            try{
                Join.Answer answer=Join.post(home.host,home.port,home.id,body);
                JSONObject welcome=new JSONObject(answer.text),server=welcome.getJSONObject("server");
                if(!Join.same(server.getString("cert"),answer.certificate))throw new javax.net.ssl.SSLException("Another certificate");
                // It is reached where it was found, whatever it calls itself.
                server.put("host",home.host);server.put("port",home.port);
                code="home1."+android.util.Base64.encodeToString(welcome.toString().getBytes(java.nio.charset.StandardCharsets.UTF_8),android.util.Base64.NO_WRAP);
            }catch(Join.Refused no){
                try{JSONObject told=new JSONObject(no.text);fault=told.optString("error");asks="code".equals(told.optString("ask"));}catch(JSONException plain){fault="";}
                if(fault.isEmpty())fault="The home didn’t let this phone in.";
            }catch(javax.net.ssl.SSLException other){fault="This is not the home it claims to be.";}
            catch(Exception e){fault="Check your connection and try again.";}
            String made=code,why=fault;boolean ask=asks;
            handler.post(()->{
                joining=null;
                if(made!=null)joined(home,made);
                else if(ask&&asksCode!=null)asksCode.accept(home,typed==null?null:why);
                else problem("Couldn’t join "+home.name,why);
                if(homesChanged!=null)homesChanged.run();
            });
        },"Join").start();
    }
    private void joined(Nearby.Home home,String code){
        try{
            if(db.paired())return;
            db.pair(db.host,code);
        }catch(Exception e){problem("Couldn’t join "+home.name,"It sent something this app can’t use.");return;}
        // Music that plays here isn't taken away by joining.
        boolean busy=song!=null&&playing&&!remote;
        output(busy?1:0,false);
        room.connect();
        if(joinedHome!=null)joinedHome.accept(busy);
    }

    /** Homes forgotten in this run: they stay joinable, but no notice brings them up again */
    final Set<String> forgotten=new HashSet<>();
    void forgetHome(){
        if(!db.paired())return;
        forgotten.add(db.pinnedId());
        if(remote)stopMusic();
        listen.join(false);room.forget();lost=null;
        db.forgetHome();hearts.unsynced();
        output(0,false);
        changed();if(homesChanged!=null)homesChanged.run();
    }

    // ---- A home coming into reach, or going out of it
    Runnable homeStays,homeLost;
    void stayHere(){
        output(1,false);
        if(homeStays!=null)homeStays.run();changed();
    }
    /** What the home was playing when it went out of reach, to go on with here */
    static final class Lost{
        final List<Song> songs;final long at;
        Lost(List<Song> songs,long at){this.songs=songs;this.at=at;}
    }
    Lost lost;
    void lose(long at){
        Lost rest=null;
        if(playing&&song!=null){
            List<Song> list=new ArrayList<>();
            for(Song item:queue.subList(Math.max(0,Math.min(index,queue.size())),queue.size()))list.add(db.live(item));
            if(!list.isEmpty())rest=new Lost(list,at);
        }
        stopMusic();
        lost=rest;if(rest!=null&&homeLost!=null)homeLost.run();
    }
    void goOn(Lost from){
        output(1,false);
        source=null;startKey=from.songs.get(0).key;startAt=Math.max(1,from.at);
        picked(null);load(from.songs,0,Place.HERE);
    }

    // ---- Taking the sound off the home. Its queue is not touched: others may be listening.
    private boolean playableHere(Song s){return s.online()||db.file(s).isFile();}
    void playHere(){
        if(!remote||song==null||fetching)return;
        Song current=db.live(song);
        if(playableHere(current)){takeHere();return;}
        // It exists only at home, so it is fetched first. Failing that, its online version plays.
        fetching=true;changed();
        Store.io.execute(()->{
            try{db.home("download",null,current);}catch(Exception e){android.util.Log.w("Playback","The home didn’t send the song");}
            handler.post(()->{
                fetching=false;
                if(remote&&song!=null){if(song.equals(current))takeHere();else playHere();}
                changed();
            });
        });
    }
    /** What Discover began goes on here as well. */
    private void takeHere(){
        long at=position();boolean on=playing;
        List<Song> list=new ArrayList<>();
        for(Song item:queue.subList(Math.max(0,Math.min(index,queue.size())),queue.size()))list.add(db.live(item));
        if(list.isEmpty())return;
        output(1,true);
        release();song=null;queue=new ArrayList<>();
        if(on){startAt=Math.max(1,at);startKey=list.get(0).key;picked(null);load(list,0,Place.HERE);}
        else{listen.join(false);settle(list,0,at);}
        if(on&&tookHere!=null)tookHere.run();
    }

    // ---- A TV plays the video in its own YouTube app, and this is its remote control
    TV tv;
    TV.Remote hand;
    List<TV> tvs=new ArrayList<>(),linked;
    boolean looking,advert;
    /** The TV that is being connected */
    TV reaching;
    int tvVolume=50;
    /** The video the TV was told to play, until it says so itself */
    String tvWant="";
    long tvFrom=-1;
    final Runnable tvOver=()->{if(tv!=null)ended();};

    List<TV> linkedTVs(){if(linked==null)linked=TV.remembered(db);return linked;}
    void findTVs(){
        if(looking)return;looking=true;changed();
        Store.io.execute(()->{List<TV> found=TV.find(this);handler.post(()->{tvs=found;looking=false;changed();});});
    }
    /** `done` hears what went wrong, or null */
    void linkTV(String code,java.util.function.Consumer<String> done){
        Store.io.execute(()->{
            try{
                TV next=TV.link(code);
                handler.post(()->{linkedTVs().remove(next);linked.add(0,next);TV.remember(db,linked);done.accept(null);connectTV(next);});
            }catch(Exception e){handler.post(()->done.accept(e instanceof java.io.IOException&&e.getMessage()!=null&&e.getMessage().startsWith("That code")?e.getMessage():"Check your connection and try again."));}
        });
    }
    void forgetTV(TV old){linkedTVs().remove(old);TV.remember(db,linked);if(old.equals(tv))leaveTV();changed();}
    void connectTV(TV next){
        if(reaching!=null)return;
        reaching=next;changed();
        new Thread(()->{
            try{
                TV.Remote made=new TV.Remote(next,this::heardTV);
                handler.post(()->{reaching=null;onTV(next,made);});
            }catch(Exception e){handler.post(()->{reaching=null;problem("Couldn’t reach "+next.name,e.getMessage()==null?TV.GONE:e.getMessage());changed();});}
        },"TV").start();
    }
    private void onTV(TV next,TV.Remote made){
        if(hand!=null)hand.close();
        boolean here=song!=null&&!remote&&song.online(),on=playing;long at=here?position():0;
        if(here){noteEpisode(false);if(tv==null)Engine.command(token,0,0);token++;if(local!=null){local.release();local=null;}}
        else if(song!=null){notePlay();release();}
        tv=next;hand=made;advert=false;
        session.setPlaybackToRemote(new VolumeProvider(VolumeProvider.VOLUME_CONTROL_ABSOLUTE,100,tvVolume){
            public void onSetVolumeTo(int v){setTVVolume(v);setCurrentVolume(tvVolume);}
            public void onAdjustVolume(int d){setTVVolume(tvVolume+d*4);setCurrentVolume(tvVolume);}
        });
        toast(next.name+" plays the videos now");
        if(here){Song now=song;queue.removeIf(s->!s.online());index=queue.indexOf(now);startAt=Math.max(1,at);startKey=song.key;if(on)load(queue,index,Place.HERE);else{loading=playing=false;publish();}}
        else if(song!=null){song=null;session.setActive(false);stopForeground(STOP_FOREGROUND_REMOVE);}
        changed();
    }
    void setTVVolume(int v){tvVolume=Math.max(0,Math.min(100,v));if(hand!=null)hand.volume(tvVolume);changed();}
    /** The song comes back here, paused where the TV was. */
    void leaveTV(){leaveTV(false);}
    private void leaveTV(boolean lost){
        if(tv==null)return;
        long at=position();noteEpisode(false);
        String name=tv.name;TV.Remote old=hand;tv=null;hand=null;tvWant="";handler.removeCallbacks(tvOver);
        if(!lost){if(playing)old.pause();old.close();}
        session.setPlaybackToLocal(attributes());
        token++;playing=loading=waiting=advert=false;clock(at);if(song!=null){startAt=Math.max(1,at);startKey=song.key;}
        if(lost)problem(name+" is gone","The song waits here where it was.");
        if(song!=null)publish();changed();
    }
    /** The queue goes to the TV, which plays on by itself even without us. */
    private void cast(){
        List<String> ids=new ArrayList<>();for(Song s:queue)ids.add(s.video);
        handler.removeCallbacks(tvOver);advert=false;tvWant=song.video;long t=token;
        hand.play(ids,index,resumeAt);tvFrom=resumeAt;resumeAt=0;
        handler.postDelayed(()->{if(t==token&&tv!=null&&!tvWant.isEmpty()){tvWant="";if(loading)problem(tv.name+" hasn’t started the video","It may still be opening YouTube.");}},12000);
    }
    private void heardTV(TV.Event e){
        if(tv==null)return;
        if(e.gone){leaveTV(true);return;}
        if(e.volume!=null){tvVolume=e.volume;changed();return;}
        if(e.video!=null&&!tvWant.isEmpty()&&!e.video.equals(tvWant))return;
        if(e.video!=null)tvWant="";
        if(song==null||remote||!tvWant.isEmpty())return;
        if(e.video!=null&&!e.video.equals(song.video)){
            // It went on by itself. What comes next here may have changed since it got its list.
            handler.removeCallbacks(tvOver);
            Song after=index+1<queue.size()?queue.get(index+1):null;
            if(sleepEnd||repeat==2||after!=null&&!after.video.equals(e.video)){boolean quiet=sleepEnd;ended();if(quiet)hand.pause();return;}
            int at=-1;for(int i=index+1;i<queue.size()&&at<0;i++)if(queue.get(i).video.equals(e.video))at=i;
            if(at<0)return; // someone else chose this one
            if(duration>40000)DiscoveryTaste.learn(db,song,DiscoveryTaste.Signal.FINISH);
            noteEpisode(true);notePlay();
            index=at;song=queue.get(at);duration=(long)(song.seconds*1000);clock(0);loopA=loopB=-1;lyrics=null;lyricNote="Looking for lyrics…";
            db.recent.remove(song);db.recent.add(0,song);if(db.recent.size()>30)db.recent.remove(30);db.save();
            loadLyrics();refill();
        }
        // Before and after an advert the TV still tells the advert's length and time.
        long told=e.duration==null?0:e.duration,whole=(long)(song.seconds*1000);
        boolean other=told>0&&(whole>0?Math.abs(told-whole)>Math.max(5000,whole*.03):told<90000);
        if(told>0&&!other)duration=told;
        long at=e.position!=null&&!other?e.position:position();
        if(told>0&&!other&&tvFrom>=0){
            // A TV that already had this video goes on where it was instead.
            if(Math.abs(at-tvFrom)>5000){at=tvFrom;hand.seek(at);}
            tvFrom=-1;
        }
        clock(at);
        if(e.advert!=null)advert=e.advert;
        if(e.ended){
            // It says so between two songs as well, so the last word is what comes in the next seconds.
            handler.removeCallbacks(tvOver);handler.postDelayed(tvOver,index+1<queue.size()?5000:600);
        }else if(e.playing!=null){
            if(e.playing)handler.removeCallbacks(tvOver);
            playing=e.playing;loading=Boolean.TRUE.equals(e.loading);if(!loading)waiting=false;
        }
        publish();
    }
    long cueVersion=-1,lyricGeneration;
    boolean readingCues;
    void loadLyrics(){
        long generation=++lyricGeneration;
        long t=token;Song selected=song;lyrics=null;cueVersion=-1;readingCues=false;
        if(selected==null)return;
        if(selected.podcast){lyricNote="Episodes have no lyrics";changed();return;}
        if(remote){
            lyricNote="Waiting for shared lyrics…";
            Store.io.execute(()->{
                try{
                    Lyrics backup=Lyrics.backup(db,selected);
                    handler.post(()->{if(generation==lyricGeneration&&selected.equals(song)&&remote&&cueVersion<0&&backup!=null){
                        lyrics=backup;lyricNote="Offline lyrics";changed();
                    }});
                }catch(Exception ignored){}
            });
            return;
        }
        Store.io.execute(()->{
            try{
                Lyrics result=Lyrics.load(db,selected);
                handler.post(()->{if(t==token&&generation==lyricGeneration&&selected.equals(song)&&cueVersion<0){
                    lyrics=result;lyricNote=result==null?Lyrics.online(db)?"No synced lyrics found":"Looking for lyrics online is off in Settings":result.status;
                    changed();
                }});
            }catch(Exception e){handler.post(()->{
                if(t==token&&generation==lyricGeneration&&selected.equals(song)&&cueVersion<0){lyricNote="Lyrics unavailable";changed();}
            });}
        });
    }
    void sharedLyrics(long version){
        Song selected=song;
        if(!remote||readingCues||version<=0||version<=cueVersion||selected==null)return;

        long generation=lyricGeneration;
        readingCues=true;
        Store.io.execute(()->{
            try{
                String raw=db.home("cues",null,selected);
                Lyrics map=Lyrics.shared(raw);
                if(map!=null&&generation==lyricGeneration) Lyrics.cache(db,selected,raw);
                handler.post(()->{
                    if(generation!=lyricGeneration||!remote||!selected.equals(song))return;
                    readingCues=false;
                    if(map==null)return;
                    if(lyrics==null||!lyrics.refine(map,-1))lyrics=map;
                    cueVersion=version;lyricNote=map.status;changed();
                });
            }catch(Exception e){
                handler.post(()->{if(generation==lyricGeneration)readingCues=false;});
            }
        });
    }
    void localPlay(){
        try{
            local=new OwnSong(this,db.file(song).getAbsolutePath(),new OwnSong.Listener(){
                public void ready(OwnSong m){
                    if(local!=m)return;
                    if(m.length()>0)duration=m.length();
                    loading=waiting=false;ready=true;refused=0;clock(0);
                    if(resumeAt>0){long to=Math.min(resumeAt,duration);resumeAt=0;m.seek(to);clock(to);}
                    if(playing)m.start();publish();
                }
                public void ended(OwnSong m){if(m==local)Playback.this.ended();}
                public void broken(OwnSong m){if(m==local)giveUp("Can’t play “"+song.title+"”","The file is damaged or of a kind this phone doesn’t know.",true);}
            });
        }catch(Exception e){fail("Couldn’t open this track");}
    }
    void event(JSONObject data){
        if(failed||remote)return;
        if(data.optLong("duration")>0)duration=data.optLong("duration");
        if(!data.isNull("position")&&resumeAt==0)clock(data.optLong("position"));
        String state=data.optString("state","");
        switch(state){
            case "ready":
                loading=waiting=false;ready=true;refused=0;stamp=SystemClock.elapsedRealtime();if(!playing&&data.optBoolean("playing",false))Engine.command(token,2,0);
                if(resumeAt>0){long to=resumeAt;resumeAt=0;seek(to);return;}
                break;
            case "buffering":clock(position());loading=true;break;
            case "ended":ended();return;
            case "error":refuse(data.isNull("code")?"":data.optString("code"),data.isNull("message")?"":data.optString("message"));return;
            default:return;
        }
        publish();
    }
    /** The song couldn't be played: it is tried again, then looked for elsewhere, before anyone hears of it. */
    void refuse(String code,String message){
        if(song==null)return;
        String cannot="Can’t play “"+song.title+"”",title=cannot,said=message.split("\n")[0].trim(),low=message.toLowerCase(Locale.ROOT);
        // Whether another song may well play, and whether this one may on a second try
        boolean goesOn=true,hiccup=false;
        if(low.contains("confirm your age"))said="YouTube only plays it after signing in.";
        else if(low.matches("(?s).*\\bbot\\b.*")){title="YouTube wants a sign-in";said="It doesn’t trust this connection right now. Try again later.";goesOn=false;}
        else if(List.of("LOGIN_REQUIRED","UNPLAYABLE","ERROR").contains(code)){if(said.isEmpty())said="YouTube doesn’t offer it here.";}
        else{goesOn=false;hiccup=true;if(said.isEmpty())said="Check your connection, then tap play.";}
        long at=Math.max(position(),resumeAt);
        if(!playing&&hiccup){
            // Paused before it had come: play asks for it again, and nothing went wrong.
            hold(at);settleHeld();return;
        }
        if(!playing||!hiccup&&!goesOn){giveUp(title,said,goesOn);return;}
        // A bad moment passes: a lost connection is worth three more tries, a refusal one.
        if(tries<(hiccup?3:1)){
            tries++;hold(at);long t=token;
            handler.postDelayed(()->{if(t==token&&held){if(heldAt>1000){startAt=heldAt;startKey=song.key;}load(queue,index,Place.HERE);}},new int[]{0,1500,5000}[tries-1]);
            return;
        }
        if(!goesOn||!song.online()||song.podcast||turnedDown.size()>=3){giveUp(title,said,goesOn);return;}
        // The same recording, put up by someone else
        Song wanted=song;String head=title,why=said;
        turnedDown.add(wanted.video);Set<String> out=new HashSet<>(turnedDown);
        hold(at);long t=token;
        Store.io.execute(()->{
            Song other=null;
            try{List<Song> found=Catalog.request(StandIn.query(wanted),null);found.removeIf(s->out.contains(s.video));other=StandIn.pick(wanted,found);}
            catch(Exception e){android.util.Log.w("Playback","The catalogue is out of reach");}
            Song instead=other;
            handler.post(()->{
                if(t!=token||!held)return;
                if(instead!=null)swap(instead,heldAt);else giveUp(head,why,true);
            });
        });
    }
    /** The song is still wanted while something is tried for it. */
    private void hold(long at){
        Engine.command(token,0,0);token++;clock(at);
        held=loading=waiting=true;ready=false;heldAt=at;publish();
    }
    /** Between two attempts there is nothing to pause: play asks for the song again. */
    private void settleHeld(){
        token++;held=loading=waiting=playing=false;startAt=Math.max(1,heldAt);startKey=song.key;clock(startAt);publish();
    }
    /** Nothing helped. A song whose turn came by itself lets the next one play, a picked one says so and stays. */
    private void giveUp(String title,String said,boolean goesOn){
        boolean more=index+1<queue.size()||repeat==1&&queue.size()>1;
        if(goesOn&&more&&refused<5&&!sleepEnd&&!chosen.equals(song.key)){
            refused++;load(queue,(index+1)%queue.size(),Place.HERE);problem(title,said);return;
        }
        fail(title,said,more);
    }
    void fail(String why){fail("Playback stopped",why==null?"Tap play to try again.":why,false);}
    void fail(String title,String why,boolean more){
        clock(position());playing=loading=waiting=held=false;failed=true;
        if(more)tell(title,why,null,R.drawable.ic_triangle_alert,"Next song",()->skip(1));else problem(title,why);
        if(!remote&&tv==null&&song!=null&&song.online())Engine.command(token,0,0);publish();
    }
    void control(JSONObject cmd){room.request(cmd,null);}
    void applyRemote(JSONObject state){
        if(!remote)return;
        List<Song> live=Speakers.resolve(db,state);
        int next=state.optInt("currentIndex",-1);
        if(next<0||next>=live.size()){stopMusic();return;}
        Song incoming=live.get(next);
        boolean different=next!=index||!incoming.equals(song);
        long total=Math.round(incoming.seconds*1000);
        long ms=RoomClock.elapsed(state);
        boolean update=different||failed||!queue.equals(live)||total!=duration||
            state.optBoolean("loading")!=loading||state.optBoolean("playing")!=playing||
            state.optLong("sequence")!=roomSequence||Math.abs(position()-ms)>350;
        roomSequence=state.optLong("sequence");roomRevision=state.optString("revision");
        // Someone else's music there: Discover doesn't add to it.
        if(different&&!queue.isEmpty()&&!queue.contains(incoming))source=null;
        failed=false;queue=live;index=next;song=incoming;duration=total;
        loading=state.optBoolean("loading");playing=state.optBoolean("playing");
        clock(ms);
        if(different){
            lyricNote="Looking for lyrics…";loopA=loopB=-1;loadLyrics();
        }
        sharedLyrics(state.optLong("cueVersion"));
        if(update)publish();
        if(different)refill();
    }
    void toggle(){
        if(song==null)return;
        if(remote){control(Store.obj("action",playing?"stop":"start"));return;}
        if(failed||(!remote&&!playing&&duration>0&&position()>=duration-50)){jump(index);return;}
        resume=false;
        if(held){settleHeld();return;}
        // Waiting to go on at its second, or not opened yet
        if(startAt>0||hand==null&&local==null&&!loading&&!song.online()){jump(index);return;}
        if(!playing&&tv==null&&getSystemService(AudioManager.class).requestAudioFocus(focus)!=1)return;
        clock(position());playing=!playing;
        if(hand!=null){if(playing)hand.resume();else hand.pause();}
        else if(local==null&&song.online())Engine.command(token,playing?1:2,0);
        else if(local!=null&&ready){if(playing)local.start();else local.pause();}
        if(!playing)noteEpisode(false);
        publish();
    }
    void seek(long ms){
        if(song==null||failed)return;
        ms=Math.max(0,Math.min(ms,duration));if(ms<loopA||ms>loopB)loopA=loopB=-1;
        clock(ms);if(remote)control(Store.obj("action","skip","index",index,"expected",index,"revision",roomRevision,"offset",ms/1000));
        else if(startAt>0)startAt=Math.max(1,ms);
        else if(held)heldAt=ms;
        else if(hand!=null)hand.seek(ms);
        else if(local==null&&song.online())Engine.command(token,3,ms);else if(local!=null&&ready)local.seek(ms);
        publish();
    }
    void previous(){if(position()>3500)seek(0);else skip(-1);}
    void skip(int n){
        if(n>0&&playing&&!loading&&position()>1000&&position()<25000){DiscoveryTaste.learn(db,song,DiscoveryTaste.Signal.SKIP);db.skipped(song);}
        if(remote){control(Store.obj("action",n<0?"previous":"next"));return;}if(!queue.isEmpty()){chosen="";load(queue,Math.floorMod(index+n,queue.size()),Place.HERE);}}
    void ended(){
        noteEpisode(true);notePlay();
        if(duration>40000&&position()>.8*duration)DiscoveryTaste.learn(db,song,DiscoveryTaste.Signal.FINISH);
        if(sleepEnd||repeat==0&&index==queue.size()-1){sleepEnd=false;playing=loading=false;clock(duration);publish();}
        else skip(repeat==2?0:1);
    }
    final Runnable tick=new Runnable(){
        public void run(){
            long now=SystemClock.elapsedRealtime();
            if(sleepAt>0&&now>=sleepAt){sleepAt=0;if(playing)toggle();}
            if(playing&&!loading&&!remote&&tv==null)hearing();
            if(playing&&!loading&&!remote&&!advert&&heardAt>0)heard+=Math.min(now-heardAt,60000);
            heardAt=now;
            if(playing&&local!=null&&ready)clock(local.position());
            ahead();
            if(playing&&!loading&&song!=null&&song.podcast&&now-notedAt>10000)noteEpisode(false);
            if(playing&&loopA>=0&&position()>=loopB)seek(loopA);
            handler.postDelayed(this,playing?(loopA>=0?55:400):1000);
        }
    };
}
