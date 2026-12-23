package io.github.lucaperullo.musyca;

import java.io.*;
import java.util.*;
import java.security.*;
import javax.net.ssl.HttpsURLConnection;
import android.os.Handler;
import android.os.Looper;

final class Trip {
    final Store db;
    final Handler ui=new Handler(Looper.getMainLooper());
    volatile boolean running,stop;
    volatile String status="Favourites and lyrics · Automatic quality";
    Runnable onChange;
    Trip(Store db){this.db=db;}
    static int quality(long free,double seconds){
        long budget=(long)((free-1024L*1024*1024)*.80);
        for(int rate:new int[]{256,160,96}){
            if((rate==256&&free<(4L<<30))||(rate==160&&free<(2L<<30)))continue;
            if(budget>=seconds*rate*125*1.12)return rate;
        }
        return 0;
    }
    void report(String text){status=text;ui.post(()->{if(onChange!=null)onChange.run();});}
    void toggle(){
        if(running){stop=true;report("Stopping after this song…");return;}
        ArrayList<Song> list=new ArrayList<>(db.hearts);
        if(list.isEmpty()){report("Heart some songs first");return;}
        if(!db.online){report("Connect to your home first");return;}
        running=true;stop=false;
        report("Checking available space…");
        Store.io.execute(()->{
            int done=0,failed=0,last=0;
            double seconds=0;
            for(Song s:list)if(!db.file(s).isFile())seconds+=Math.max(30,s.seconds);
            String reason="";
            try{
                for(Song s:list){
                    if(stop){reason=" · stopped";break;}
                    try{
                        if(!db.file(s).isFile()){
                            int rate=quality(db.ctx.getFilesDir().getUsableSpace(),seconds);
                            if(rate==0){reason=" · low space";break;}
                            seconds-=Math.max(30,s.seconds);
                            last=rate;
                            report("Saving "+(done+failed+1)+" of "+list.size()+" · "+rate+" kbps");
                            download(s,rate);
                        }
                        done++;
                        try{String map=db.home("cues",null,s);if(Lyrics.shared(map)!=null)Lyrics.cache(db,s,map);}catch(Exception ignored){}
                    }catch(Exception e){failed++;}
                }
            }finally{
                running=false;
                report(done+" of "+list.size()+" on phone"+(failed>0?" · "+failed+" unavailable":last>0?" · "+last+" kbps":"")+reason);
            }
        });
    }
    void download(Song song,int rate)throws Exception{
        HttpsURLConnection h=db.openHome("trip");
        h.setRequestProperty("X-Song",song.key);h.setRequestProperty("X-Quality",Integer.toString(rate));
        h.setReadTimeout(180000);
        File tmp=File.createTempFile("trip-", ".tmp",db.ctx.getFilesDir());
        try{
            if(h.getResponseCode()!=200)throw new IOException();
            MessageDigest hash=MessageDigest.getInstance("SHA-256");
            long allowed=Math.min(268435456,db.ctx.getFilesDir().getUsableSpace()-(1L<<30));
            try(InputStream in=new DigestInputStream(h.getInputStream(),hash);OutputStream out=new FileOutputStream(tmp)){
                Store.transfer(in,out,allowed);
            }
            if(tmp.length()==0||!Store.hex(hash.digest()).equals(h.getHeaderField("X-Content-SHA256")))throw new IOException();
            if(!tmp.renameTo(db.tripFile(song)))throw new IOException();
        }finally{tmp.delete();h.disconnect();}
    }
}
