package io.github.lucaperullo.musyca;

import android.media.*;
import java.io.*;
import javax.net.ssl.HttpsURLConnection;

// This client only reads the household music stream. It has no capture API.
final class ListenHere {
    final Store db;
    private volatile long generation;
    volatile boolean joined;
    volatile float level=.18f;
    volatile AudioTrack output;
    ListenHere(Store db){this.db=db;}
    void setLevel(float v){level=v;AudioTrack t=output;if(t!=null)try{t.setVolume(v);}catch(IllegalStateException ignored){}}
    void join(boolean value){
        if(value==joined)return;
        long id=++generation;
        joined=value;
        if(!value){AudioTrack t=output;if(t!=null)try{t.pause();t.flush();}catch(IllegalStateException ignored){}return;}
        new Thread(()->{
            android.os.Process.setThreadPriority(android.os.Process.THREAD_PRIORITY_AUDIO);
            while(id==generation){
                try{receive(id);}catch(Exception unavailable){}
                if(id==generation)android.os.SystemClock.sleep(1200);
            }
        },"Music output").start();
    }
    void receive(long id)throws Exception{
        HttpsURLConnection h=db.openHome("listen");
        AudioTrack sink=null;
        try{
            if(h.getResponseCode()!=200||!"application/vnd.ymusic.pcm".equals(h.getContentType()))return;
            DataInputStream in=new DataInputStream(new BufferedInputStream(h.getInputStream(),32768));
            byte[] pcm=new byte[65536];
            int rate=0,channels=0;
            while(id==generation){
                int size=Integer.reverseBytes(in.readInt()),hz=Integer.reverseBytes(in.readInt()),ch=Integer.reverseBytes(in.readInt());
                if(size==0){
                    if(sink!=null){sink.pause();sink.flush();sink.release();if(output==sink)output=null;sink=null;}
                    continue;
                }
                if(size<0||size>pcm.length||hz<8000||hz>192000||(ch!=1&&ch!=2)||size%(2*ch)!=0)break;
                in.readFully(pcm,0,size);
                if(id!=generation)break;
                if(in.available()>hz*ch/3)continue;
                if(sink==null||rate!=hz||channels!=ch){
                    if(sink!=null)sink.release();
                    rate=hz;channels=ch;
                    int mask=ch==1?AudioFormat.CHANNEL_OUT_MONO:AudioFormat.CHANNEL_OUT_STEREO;
                    int min=AudioTrack.getMinBufferSize(rate,mask,AudioFormat.ENCODING_PCM_16BIT);
                    if(min<=0)return;
                    sink=new AudioTrack.Builder().setAudioAttributes(Playback.attributes())
                        .setAudioFormat(new AudioFormat.Builder().setSampleRate(rate).setEncoding(AudioFormat.ENCODING_PCM_16BIT).setChannelMask(mask).build())
                        .setTransferMode(AudioTrack.MODE_STREAM).setBufferSizeInBytes(Math.max(min,rate*ch/8)).build();
                    sink.setVolume(level);output=sink;sink.play();
                }
                int offset=0;
                while(offset<size&&id==generation){
                    int written=sink.write(pcm,offset,size-offset);
                    if(written<=0)return;
                    offset+=written;
                }
            }
        }finally{
            if(output==sink)output=null;
            if(sink!=null)sink.release();
            h.disconnect();
        }
    }
}
