package io.github.lucaperullo.musyca;

import android.media.*;
import android.os.*;
import java.nio.ByteBuffer;

/** A song in a file. It plays through the engine, so that its singer can be turned down. What the engine can't
 * read, the phone's own player plays, with the singer as loud as ever. */
final class OwnSong {
    interface Listener { void ready(OwnSong song);void ended(OwnSong song);void broken(OwnSong song); }
    private final Handler handler=new Handler(Looper.getMainLooper());
    private final PowerManager.WakeLock awake;
    private final Listener listener;
    private final Object lock=new Object();
    private volatile boolean playing,gone;
    private long duration;
    // Under lock: where the next jump goes, and what the track says
    private long jump=-1,base;
    private int rate;
    private AudioTrack track;
    private MediaPlayer other;

    OwnSong(Playback p,String path,Listener listener){
        this.listener=listener;
        awake=p.getSystemService(PowerManager.class).newWakeLock(PowerManager.PARTIAL_WAKE_LOCK,"Music:song");
        awake.setReferenceCounted(false);
        new Thread(()->play(p,path),"Own song").start();
    }
    /** Whether its singer can be turned down */
    boolean singer(){return other==null;}
    long length(){return duration;}

    private void play(Playback p,String path){
        android.os.Process.setThreadPriority(android.os.Process.THREAD_PRIORITY_AUDIO);
        long song=Engine.ownOpen(path);
        if(song==0){handler.post(()->otherPlayer(p,path));return;}
        try{
            rate=Engine.ownRate(song);duration=Engine.ownLength(song);
            ByteBuffer pcm=ByteBuffer.allocateDirect(8192);
            AudioTrack t=new AudioTrack.Builder().setAudioAttributes(Playback.attributes())
                .setAudioFormat(new AudioFormat.Builder().setEncoding(2).setChannelMask(12).setSampleRate(rate).build())
                .setBufferSizeInBytes(Math.max(AudioTrack.getMinBufferSize(rate,12,2)*2,rate)).build();
            synchronized(lock){track=t;}
            handler.post(()->{if(!gone)listener.ready(this);});
            long total=0,done=0;boolean over=false,told=false;
            pcm.limit(0);
            while(!gone){
                synchronized(lock){
                    if(jump>=0){
                        t.pause();t.flush();
                        base=jump;jump=-1;total=0;over=told=false;pcm.limit(0);
                        Engine.ownSeek(song,base);
                    }
                    if(playing!=(t.getPlayState()==AudioTrack.PLAYSTATE_PLAYING)&&!told){if(playing)t.play();else t.pause();}
                }
                if(!playing||told){Thread.sleep(8);continue;}
                if(!pcm.hasRemaining()&&!over){
                    pcm.clear();int n=Engine.ownPull(song,pcm);pcm.limit(n*4);
                    if(n==0){over=true;done=SystemClock.elapsedRealtime()+600;}
                }
                if(over){
                    // Until the last of it has been heard
                    if((t.getPlaybackHeadPosition()&0xffffffffL)>=total||SystemClock.elapsedRealtime()>done){
                        told=true;handler.post(()->{if(!gone)listener.ended(this);});
                    }else Thread.sleep(8);
                    continue;
                }
                int wrote=t.write(pcm,pcm.remaining(),AudioTrack.WRITE_NON_BLOCKING);
                if(wrote<0)throw new IllegalStateException("Audio device unavailable");
                total+=wrote/4;
                if(pcm.hasRemaining())Thread.sleep(6);
            }
        }catch(Exception e){
            android.util.Log.w("OwnSong","Playback stopped",e);
            handler.post(()->{if(!gone)listener.broken(this);});
        }finally{
            synchronized(lock){if(track!=null){track.release();track=null;}}
            Engine.ownClose(song);
        }
    }
    private void otherPlayer(Playback p,String path){
        if(gone)return;
        try{
            other=new MediaPlayer();other.setAudioAttributes(Playback.attributes());other.setDataSource(path);
            other.setOnPreparedListener(m->{if(!gone){duration=m.getDuration();listener.ready(this);if(playing)m.start();}});
            other.setOnCompletionListener(m->{if(!gone)listener.ended(this);});
            other.setOnErrorListener((m,w,x)->{if(!gone)listener.broken(this);return true;});
            other.prepareAsync();
        }catch(Exception e){listener.broken(this);}
    }

    void start(){
        playing=true;awake.acquire(12*3600*1000L);
        if(other!=null)other.start();
    }
    void pause(){
        playing=false;awake.release();
        if(other!=null)other.pause();
        else synchronized(lock){if(track!=null&&track.getPlayState()==AudioTrack.PLAYSTATE_PLAYING)track.pause();}
    }
    void seek(long ms){
        if(other!=null)other.seekTo(ms,MediaPlayer.SEEK_CLOSEST);
        else synchronized(lock){jump=ms*rate/1000;}
    }
    long position(){
        if(other!=null)return other.getCurrentPosition();
        synchronized(lock){
            if(track==null||rate==0)return 0;
            long frame=jump>=0?jump:base+(track.getPlaybackHeadPosition()&0xffffffffL);
            return Math.min(frame*1000/rate,duration>0?duration:Long.MAX_VALUE);
        }
    }
    void release(){
        gone=true;playing=false;awake.release();
        if(other!=null){other.release();other=null;}
        // Quiet at once; the thread puts the rest away.
        synchronized(lock){if(track!=null){track.pause();track.flush();}}
    }
}
