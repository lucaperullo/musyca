package io.github.lucaperullo.musyca;

import android.media.*;
import android.os.*;
import java.nio.*;
import org.json.JSONObject;

class Engine {
    static { System.loadLibrary("musyca"); }
    static native void open(String cache);
    static native void load(long t,String video);
    static native void next(String video);
    static native void command(long t,int cmd,long ms);
    static native int poll(long t,ByteBuffer data,int[] state);
    static native void report(long t,int generation,long head,long written,long us);
    /** Where the package keeps what tells the singer from the music */
    static native void singerModel(String path,long offset,long size);
    /** How much of the singer is heard, 0 to 1, and whether to look for the voice before it is turned down */
    static native void singer(float level,boolean ready);
    /** 0 not looking, 1 looking, 2 found, -1 not in this song */
    static native int singerState();
    static native long ownOpen(String path);
    static native int ownRate(long song);
    static native long ownLength(long song);
    static native void ownSeek(long song,long frame);
    static native int ownPull(long song,ByteBuffer data);
    static native void ownClose(long song);
    static volatile Playback owner;
    static boolean opened;
    static void received(long token,byte[] json){
        Playback s=owner;if(s!=null)s.handler.post(()->{
            if(owner!=s||s.token!=token)return;
            try{s.event(new JSONObject(new String(json,java.nio.charset.StandardCharsets.UTF_8)));}
            catch(Exception e){s.fail(e.getMessage());}
        });
    }
    static void ready(Playback service){if(!opened){open(service.getCacheDir()+"/playback");opened=true;}}
    /** The song that probably follows. YouTube makes a guest wait before it sends many songs, counted from
     * when they were asked for. Asked early, nobody hears it. Null only starts the engine. */
    static void ahead(Playback service,String video){ready(service);next(video);}
    private static final java.util.Map<String,Long> likely=new java.util.HashMap<>();
    /** Songs on the page that may be picked next. Asked for now, they start at once when they are. Fewer where data costs. */
    static void likely(Playback p,java.util.List<Song> songs){
        // Not while a picked song is on its way, and not when the music plays elsewhere
        if(p.tv!=null||p.remote||p.route!=1&&p.db.online||p.loading&&p.playing)return;
        long now=SystemClock.elapsedRealtime();
        likely.values().removeIf(at->now-at>=150000);
        android.net.ConnectivityManager net=p.getSystemService(android.net.ConnectivityManager.class);
        int most=net.getRestrictBackgroundStatus()==android.net.ConnectivityManager.RESTRICT_BACKGROUND_STATUS_ENABLED?0:net.isActiveNetworkMetered()?2:4;
        for(Song s:songs){
            if(most<=0||likely.size()>=12)return;
            if(!s.online()||likely.containsKey(s.video)||p.db.file(s).isFile())continue;
            most--;likely.put(s.video,now);ahead(p,s.video);
        }
    }
    static void play(Playback service,long token,String video){
        owner=service;ready(service);
        load(token,video);
        new Thread(()->output(service,token),"Sound").start();
    }
    static void output(Playback p,long t){
        android.os.Process.setThreadPriority(android.os.Process.THREAD_PRIORITY_AUDIO);
        int[] state=new int[5];int gen=-1,rate=0,ch=0;
        long total=0;AudioTrack track=null;
        ByteBuffer pcm=ByteBuffer.allocateDirect(8192);
        try{
            while(owner==p&&p.token==t){
                pcm.clear();int n=poll(t,pcm,state);
                if(n<0){Thread.sleep(24);continue;}
                if(rate!=state[1]||ch!=state[2]||gen!=state[0]){
                    if(track!=null){track.pause();track.flush();track.release();track=null;}
                    total=0;rate=state[1];ch=state[2];gen=state[0];
                }
                if(rate<=0||ch<=0){Thread.sleep(10);continue;}
                if(track==null){
                    int mask=ch==1?4:12;
                    track=new AudioTrack.Builder().setAudioAttributes(Playback.attributes())
                        .setAudioFormat(new AudioFormat.Builder().setEncoding(2).setChannelMask(mask).setSampleRate(rate).build())
                        .setBufferSizeInBytes(Math.max(AudioTrack.getMinBufferSize(rate,mask,2)*2,rate*ch/4)).build();
                }
                if(state[3]!=0){
                    if(track.getPlayState()!=3)track.play();
                    if(n>0){
                        int wrote=track.write(pcm,n,AudioTrack.WRITE_BLOCKING);
                        if(wrote<0)throw new IllegalStateException("Audio device unavailable");
                        total+=wrote/(ch*2);
                    }
                }else if(track.getPlayState()==3)track.pause();
                long head=track.getPlaybackHeadPosition()&0xffffffffL;
                report(t,gen,head,total,track.getBufferSizeInFrames()*1000000L/rate);
                if(n==0)Thread.sleep(6);
            }
        }catch(Exception e){p.handler.post(()->{if(t==p.token)p.fail("Audio output failed");});}
        finally{if(track!=null){track.pause();track.flush();track.release();}}
    }
}
