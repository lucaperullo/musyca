package io.github.lucaperullo.musyca;

import android.graphics.*;
import android.widget.*;
import android.media.MediaMetadataRetriever;
import android.util.LruCache;
import java.io.*;
import java.util.concurrent.*;
import java.net.*;
import java.util.*;
import java.util.function.Consumer;

class Art {
    static LruCache<String,Bitmap> images=new LruCache<>(28000000){protected int sizeOf(String key,Bitmap image){return image.getAllocationByteCount();}};
    static ExecutorService workers=Executors.newFixedThreadPool(3);
    static final Set<String> noArt=ConcurrentHashMap.newKeySet();
    static Map<String,List<Consumer<Bitmap>>> requests=new HashMap<>();
    static void request(Store db,Song song,Consumer<Bitmap> block){
        if(song==null)return;
        Bitmap found=images.get(song.key);if(found!=null){block.accept(found);return;}
        if(noArt.contains(song.key))return;
        List<Consumer<Bitmap>> list=requests.get(song.key);
        if(list!=null){list.add(block);return;}
        list=new ArrayList<>();list.add(block);requests.put(song.key,list);
        workers.execute(()->{
            Bitmap result=null;
            try{
                File f=new File(db.ctx.getCacheDir(),song.key+(song.online()?"-large.jpg":".jpg"));
                if(!f.isFile()){
                    byte[] data=null;
                    if(song.online()&&song.art.matches("https://[a-zA-Z0-9.-]+\\.(googleusercontent\\.com|ytimg\\.com|ggpht\\.com)/.*")){
                        HttpURLConnection h=(HttpURLConnection)new URL(song.art.replaceAll("=w[0-9]+-h[0-9]+","=w800-h800")).openConnection();h.setConnectTimeout(6000);h.setReadTimeout(7000);
                        try(InputStream in=h.getInputStream();ByteArrayOutputStream out=new ByteArrayOutputStream()){Store.transfer(in,out,5000000);data=out.toByteArray();}
                    }else if(!song.online()&&db.file(song).exists()){
                        MediaMetadataRetriever m=new MediaMetadataRetriever();try{m.setDataSource(db.file(song).getPath());data=m.getEmbeddedPicture();}finally{m.release();}
                    }
                    if(data==null&&!song.online()&&!song.remote.isEmpty()&&db.online){
                        db.home("cover",null,song);
                        if(!f.isFile())noArt.add(song.key);
                    }
                    if(data!=null)try(FileOutputStream out=new FileOutputStream(f)){out.write(data);}
                }
                if(f.isFile()){
                    BitmapFactory.Options opt=new BitmapFactory.Options();opt.inJustDecodeBounds=true;BitmapFactory.decodeFile(f.getPath(),opt);
                    opt.inJustDecodeBounds=false;opt.inSampleSize=Math.max(1,Math.max(opt.outWidth,opt.outHeight)/640);result=BitmapFactory.decodeFile(f.getPath(),opt);
                }
            }catch(Exception e){android.util.Log.d("Cover","Using generated sleeve");}
            Bitmap finalImage=result;
            db.ctx.getMainExecutor().execute(()->{
                List<Consumer<Bitmap>> listeners=requests.remove(song.key);
                if(finalImage!=null){images.put(song.key,finalImage);for(Consumer<Bitmap> b:listeners)b.accept(finalImage);}
            });
        });
    }
}
