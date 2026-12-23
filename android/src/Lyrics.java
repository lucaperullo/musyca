package io.github.lucaperullo.musyca;

import java.io.*;
import java.util.*;
import java.util.concurrent.*;
import java.util.regex.*;
import java.security.*;
import java.net.*;
import android.net.Uri;
import org.json.*;

final class Lyrics {
    static class Word {
        final String text;
        volatile long start,end;
        Word(String s,long a,long b){text=s;start=a;end=b;}
    }
    static class Line {
        List<Word> words=new ArrayList<>();
        long start(){return words.get(0).start;}
        long end(){return words.get(words.size()-1).end;}
        String label(){StringBuilder s=new StringBuilder();for(Word w:words){if(s.length()>0)s.append(' ');s.append(w.text);}return s.toString();}
    }
    List<Line> lines=new ArrayList<>();
    String status="Estimated",plain;
    static Pattern tag=Pattern.compile("[\\[<](\\d+):(\\d{1,2}(?:\\.\\d+)?)[\\]>]");
    static long ms(Matcher m){return (long)((Long.parseLong(m.group(1))*60+Double.parseDouble(m.group(2)))*1000);}
    static Lyrics parse(String text,double duration){
        Lyrics l=new Lyrics();TreeMap<Long,String> map=new TreeMap<>();
        for(String row:text.split("\\r?\\n")){
            Matcher m=tag.matcher(row);
            while(m.find()&&row.charAt(m.start())=='[')map.put(ms(m),row.substring(m.end()).replaceFirst("^(\\[[0-9:.]+\\])+","").trim());
        }
        for(long a:map.keySet()){
            String s=map.get(a);if(s.isEmpty())continue;
            Long next=map.higherKey(a);long b=Math.min(a+6800,next==null?(duration*1000>a?(long)(duration*1000):a+4000):next);
            Line line=new Line();Matcher m=tag.matcher(s);long prev=a;int offset=0;
            while(m.find()){
                split(line,s.substring(offset,m.start()),prev,ms(m));prev=ms(m);offset=m.end();l.status="Timed lyrics";
            }
            split(line,s.substring(offset),prev,b);
            if(!line.words.isEmpty())l.lines.add(line);
        }
        return l.lines.isEmpty()?null:l;
    }
    static void split(Line line,String s,long a,long b){
        if(s.trim().isEmpty())return;
        String[] parts=s.trim().split("\\s+");int total=0;for(String p:parts)total+=p.length()+1;
        b=Math.min(Math.max(a+100,b),a+Math.max(800,total*118));int k=0;
        for(String p:parts){long from=a+(b-a)*k/total;k+=p.length()+1;line.words.add(new Word(p,from,a+(b-a)*k/total));}
    }
    static Lyrics shared(String data)throws Exception {
        if(data.equals("null"))return null;
        JSONObject map=new JSONObject(data);
        if(map.optString("kind").equals("instrumental")||!map.optString("plain").isEmpty()){
            Lyrics plain=new Lyrics();
            plain.plain=map.optString("kind").equals("instrumental")?"Instrumental":map.optString("plain");
            plain.status=plain.plain.equals("Instrumental")?"Instrumental":"Untimed lyrics";
            return plain;
        }
        JSONArray array=map.getJSONArray("words");
        Lyrics l=new Lyrics();Line line=null;int group=-2;long previous=-1;
        for(int i=0;i<array.length();i++){
            JSONObject row=array.getJSONObject(i);
            long start=Math.round(row.getDouble("start")*1000),end=Math.round(row.getDouble("end")*1000);
            if(start<0||start<previous||end<=start)return null;
            previous=start;
            int number=row.optInt("lineNumber",-1);
            if(line==null||group!=number||line.words.size()>=9){line=new Line();l.lines.add(line);}
            group=number;line.words.add(new Word(row.getString("text"),start,end));
        }
        l.status=map.optString("kind").equals("speech")?"Server transcript":
            map.optInt("matched")>0?"Voice matched":"Estimated";
        return l.lines.isEmpty()?null:l;
    }
    boolean refine(Lyrics other,long cutoff){
        if(plain!=null||other.plain!=null)return false;
        if(lines.size()!=other.lines.size())return false;
        for(int i=0;i<lines.size();i++){
            Line line=lines.get(i),next=other.lines.get(i);
            if(line.words.size()!=next.words.size()||!line.label().equals(next.label()))return false;
        }
        for(int i=0;i<lines.size();i++){
            Line line=lines.get(i),next=other.lines.get(i);
            for(int j=0;j<line.words.size();j++){
                Word old=line.words.get(j),word=next.words.get(j);
                if(Math.min(old.start,word.start)>cutoff){old.start=word.start;old.end=word.end;}
            }
        }
        status=other.status;return true;
    }
    static File backupPath(Store db,Song song){
        if(!song.key.matches("[a-zA-Z0-9_-]{1,96}"))throw new IllegalArgumentException();
        return new File(db.ctx.getFilesDir(),song.key+".shared.json");
    }
    static void cache(Store db,Song song,String raw){
        try{
            android.util.AtomicFile file=new android.util.AtomicFile(backupPath(db,song));
            FileOutputStream out=file.startWrite();
            try{out.write(raw.getBytes(java.nio.charset.StandardCharsets.UTF_8));file.finishWrite(out);}
            catch(Exception e){file.failWrite(out);}
        }catch(Exception ignored){}
    }
    static Lyrics backup(Store db,Song song)throws Exception{
        File file=backupPath(db,song);
        return file.isFile()?shared(Store.text(new FileInputStream(file))):null;
    }
    static boolean online(Store db){return db.prefs.getBoolean("lyricsOnline",true);}
    static Lyrics load(Store db,Song song)throws Exception{
        File manual=new File(db.ctx.getFilesDir(),song.key+".lrc");
        if(manual.isFile())return parse(Store.text(new FileInputStream(manual)),song.seconds);
        try{Lyrics stored=backup(db,song);if(stored!=null)return stored;}catch(Exception ignored){}
        if(!song.online()&&db.paired()&&song.key.matches("[a-f0-9]{64}")){
            String data=db.home("lyrics",null,song);if(data.equals("null"))return null;
            JSONArray a=new JSONArray(data);Lyrics l=new Lyrics();Line line=null;int group=-2;
            for(int i=0;i<a.length();i++){
                JSONObject o=a.getJSONObject(i);long from=(long)(o.getDouble("start")*1000),to=(long)(o.getDouble("end")*1000);
                int number=o.optInt("lineNumber",-1);
                if(line==null||group!=number||(number==-1&&(line.words.size()>=6||from-line.end()>550))){line=new Line();l.lines.add(line);}
                group=number;line.words.add(new Word(o.getString("text"),from,to));
            }
            l.status="Server timing";return l.lines.isEmpty()?null:l;
        }
        File cache=new File(db.ctx.getCacheDir(),song.key+".lrc");
        String text="";
        if(cache.exists())text=Store.text(new FileInputStream(cache));
        else if(!online(db))return null;
        else{
            double best=song.seconds>0?Math.max(12,song.seconds*.05):Double.MAX_VALUE;
            for(String query:new String[]{"track_name="+Uri.encode(song.title)+"&artist_name="+Uri.encode(song.artist),"q="+Uri.encode(song.title.split("[\\[(]")[0]+" "+song.artist)}){
                HttpURLConnection h=(HttpURLConnection)new URL("https://lrclib.net/api/search?"+query).openConnection();
                h.setConnectTimeout(8000);h.setReadTimeout(10000);h.setRequestProperty("User-Agent","Musyca/1.0");
                JSONArray list=new JSONArray(Store.text(h.getInputStream()));
                for(int i=0;i<list.length();i++){
                    JSONObject r=list.getJSONObject(i);
                    if(r.isNull("syncedLyrics"))continue;
                    double diff=Math.abs(r.optDouble("duration",song.seconds)-song.seconds);
                    if(diff<best){best=diff;text=r.getString("syncedLyrics");}
                }
                if(!text.isEmpty())break;
            }
            if(!text.isEmpty())try(FileOutputStream out=new FileOutputStream(cache)){out.write(text.getBytes("UTF-8"));}
        }
        return parse(text,song.seconds);
    }
}
