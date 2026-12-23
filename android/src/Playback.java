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
    MediaPlayer local;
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
    java.util.function.Consumer<String> alert;
    void toast(String s){if(alert!=null)alert.accept(s);}
    public void onCreate(){
        super.onCreate();db=new Store(this);listen=new ListenHere(db);trip=new Trip(db);route=db.prefs.getInt("route",0);hearts=new HeartSync(this);room=new RoomClock(this);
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
            if(remote||change==AudioManager.AUDIOFOCUS_LOSS_TRANSIENT_CAN_DUCK)return;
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
    final BroadcastReceiver noisy=new BroadcastReceiver(){public void onReceive(Context c,Intent i){if(playing&&!remote)toggle();}};
    public int onStartCommand(Intent intent,int flags,int id){
        if(intent!=null&&song!=null&&intent.getAction()!=null)switch(intent.getAction()){
            case "toggle":toggle();break;case "next":skip(1);break;case "prev":previous();break;case "stop":stopMusic();break;
        }
        return START_NOT_STICKY;
    }
    public void onDestroy(){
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
        if(!remote&&song!=null&&song.online())Engine.command(old,0,0);
        remote=ready=playing=loading=false;
    }
    void stopMusic(){listen.join(false);release();song=null;session.setActive(false);getSystemService(AudioManager.class).abandonAudioFocusRequest(focus);stopForeground(STOP_FOREGROUND_REMOVE);stopSelf();changed();}
    long roomSequence;
    String roomRevision="";
    void now(Song song){play(List.of(song),0,true);}
    void play(List<Song> items,int start){play(items,start,false);}
    void play(List<Song> items,int start,boolean single){
        if(items.isEmpty()||start<0||start>=items.size())return;
        release();queue=new ArrayList<>();for(Song s:items)queue.add(db.live(s));index=start;song=queue.get(start);
        long t=token;Song selection=song;
        lyrics=null;lyricNote="Looking for lyrics…";loopA=loopB=-1;clock(0);duration=(long)(song.seconds*1000);
        loading=playing=true;failed=false;resume=false;
        db.recent.remove(song);db.recent.add(0,song);if(db.recent.size()>30)db.recent.remove(30);db.save();
        remote=route!=1&&db.online&&(!db.localHostOnly()||queue.stream().noneMatch(Song::online))&&queue.stream().allMatch(s->s.online()||!s.remote.isEmpty());
        startForegroundService(new Intent(this,Playback.class));publish();
        if(!remote)listen.join(false);
        if(!remote&&getSystemService(AudioManager.class).requestAudioFocus(focus)!=AudioManager.AUDIOFOCUS_REQUEST_GRANTED){fail("Audio focus unavailable");return;}
        if(remote){
            List<Song> selected=new ArrayList<>(queue.subList(start,Math.min(start+100,queue.size())));
            control(Store.obj("action",single?"now":"set","tracks",Song.array(selected)));
        }else if(db.file(song).isFile())localPlay();
        else if(song.online())Engine.play(this,t,song.video);
        else Store.serial.execute(()->{
            try{db.home("download",null,selection);handler.post(()->{if(t==token)localPlay();});}
            catch(Exception e){handler.post(()->{if(t==token)fail("Connect at home to save this song");});}
        });
        loadLyrics();
        handler.postDelayed(()->{if(t==token&&!remote&&loading)fail("Playback timed out. Tap play to retry.");},55000);
    }
    long cueVersion=-1,lyricGeneration;
    boolean readingCues;
    void loadLyrics(){
        long generation=++lyricGeneration;
        long t=token;Song selected=song;lyrics=null;cueVersion=-1;readingCues=false;
        if(selected==null)return;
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
            local=new MediaPlayer();local.setAudioAttributes(attributes());local.setWakeMode(this,PowerManager.PARTIAL_WAKE_LOCK);
            local.setDataSource(db.file(song).getAbsolutePath());local.setOnPreparedListener(m->{if(local!=m)return;
                duration=m.getDuration();loading=false;ready=true;clock(0);if(playing)m.start();publish();});
            local.setOnCompletionListener(m->{if(m==local)ended();});
            local.setOnErrorListener((m,w,x)->{if(m==local)fail("Unsupported or damaged audio");return true;});
            local.prepareAsync();
        }catch(Exception e){fail("Couldn’t open this track");}
    }
    void event(JSONObject data){
        if(failed||remote)return;
        if(data.optLong("duration")>0)duration=data.optLong("duration");
        if(!data.isNull("position"))clock(data.optLong("position"));
        String state=data.optString("state","");
        switch(state){
            case "ready":loading=false;ready=true;stamp=SystemClock.elapsedRealtime();if(!playing&&data.optBoolean("playing",false))Engine.command(token,2,0);break;
            case "buffering":clock(position());loading=true;break;
            case "ended":ended();return;
            case "error":fail(data.isNull("message")?"Guest playback unavailable ("+data.optString("code","stream")+")":data.optString("message"));return;
            default:return;
        }
        publish();
    }
    void fail(String why){clock(position());playing=loading=false;failed=true;toast(why==null?"Playback error":why);if(!remote&&song!=null&&song.online())Engine.command(token,0,0);publish();}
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
        failed=false;queue=live;index=next;song=incoming;duration=total;
        loading=state.optBoolean("loading");playing=state.optBoolean("playing");
        clock(ms);
        if(different){
            lyricNote="Looking for lyrics…";loopA=loopB=-1;loadLyrics();
        }
        sharedLyrics(state.optLong("cueVersion"));
        if(update)publish();
    }
    void toggle(){
        if(song==null)return;
        if(remote){control(Store.obj("action",playing?"stop":"start"));return;}
        if(failed||(!remote&&!playing&&duration>0&&position()>=duration-50)){play(queue,index);return;}
        resume=false;
        if(!playing&&getSystemService(AudioManager.class).requestAudioFocus(focus)!=1)return;
        clock(position());playing=!playing;
        if(local==null&&song.online())Engine.command(token,playing?1:2,0);
        else if(local!=null&&ready){if(playing)local.start();else local.pause();}
        publish();
    }
    void seek(long ms){
        if(song==null||failed)return;
        ms=Math.max(0,Math.min(ms,duration));if(ms<loopA||ms>loopB)loopA=loopB=-1;
        clock(ms);if(remote)control(Store.obj("action","skip","index",index,"expected",index,"revision",roomRevision,"offset",ms/1000));
        else if(local==null&&song.online())Engine.command(token,3,ms);else if(local!=null&&ready)local.seekTo(ms,MediaPlayer.SEEK_CLOSEST);
        publish();
    }
    void previous(){if(position()>3500)seek(0);else skip(-1);}
    void skip(int n){
        if(n>0&&playing&&!loading&&position()>1000&&position()<25000)DiscoveryTaste.learn(db,song,DiscoveryTaste.Signal.SKIP);
        if(remote){control(Store.obj("action",n<0?"previous":"next"));return;}if(!queue.isEmpty())play(queue,Math.floorMod(index+n,queue.size()));}
    void ended(){
        if(duration>40000&&position()>.8*duration)DiscoveryTaste.learn(db,song,DiscoveryTaste.Signal.FINISH);
        if(sleepEnd||repeat==0&&index==queue.size()-1){sleepEnd=false;playing=loading=false;clock(duration);publish();}
        else skip(repeat==2?0:1);
    }
    final Runnable tick=new Runnable(){
        public void run(){
            long now=SystemClock.elapsedRealtime();
            if(sleepAt>0&&now>=sleepAt){sleepAt=0;if(playing)toggle();}
            if(playing&&local!=null&&ready)clock(local.getCurrentPosition());
            if(playing&&loopA>=0&&position()>=loopB)seek(loopA);
            handler.postDelayed(this,playing?(loopA>=0?55:400):1000);
        }
    };
}
