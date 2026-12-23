package io.github.lucaperullo.musyca;
import java.util.concurrent.Future;

import org.json.*;
import java.util.*;
import java.net.*;
import java.text.Normalizer;

class Catalog {
    // Limit radio fetches independently so the playback, artwork and lyric
    // executors stay available while the listener changes the mix.
    static final java.util.concurrent.ExecutorService stationsIO=java.util.concurrent.Executors.newFixedThreadPool(3);
    static List<Song> request(String query,Song seed)throws Exception{
        String region=Locale.getDefault().getCountry();
        // It refuses the whole question when it doesn't know the country, as with China.
        List<Song> found=request(query,seed,region.length()==2?region:"IT");
        return found==null?request(query,seed,"US"):found;
    }
    static List<Song> request(String query,Song seed,String country)throws Exception{
        String origin="https://music.youtube.com",version="1.20260707.12.00";
        HttpURLConnection h=(HttpURLConnection)new URL(origin+"/youtubei/v1/"+(seed==null?"search":"next")+"?prettyPrint=false").openConnection();
        h.setConnectTimeout(9000);h.setReadTimeout(14000);h.setRequestMethod("POST");
        h.setRequestProperty("User-Agent","Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15");
        h.setRequestProperty("Origin",origin);h.setRequestProperty("X-Youtube-Client-Name","67");h.setRequestProperty("X-Youtube-Client-Version",version);
        JSONObject data=seed==null?Store.obj("query",query,"params","EgWKAQIIAWoKEAkQBRAKEAMQBA%3D%3D"):
            Store.obj("videoId",seed.video,"playlistId","RDAMVM"+seed.video,"isAudioOnly",true);
        Store.put(data,"context",Store.obj("client",Store.obj("clientName","WEB_REMIX","clientVersion",version,"hl","en","gl",country,"platform","DESKTOP")));
        Store.send(h,data);
        if(h.getResponseCode()==400&&!country.equals("US"))return null;
        List<Song> out=new ArrayList<>();
        visit(new JSONObject(Store.text(h.getInputStream())),out,seed);return out;
    }
    // ---- Podcasts

    static final class Show{
        String id="",name="",by="",art="",more="";
        final List<Song> episodes=new ArrayList<>();
        /** Drawn like a song */
        Song face(){Song s=new Song("show-"+id,name,by,"stream",0);s.art=art;s.video=id;return s;}
    }
    static JSONObject ask(String path,JSONObject data)throws Exception{
        String region=Locale.getDefault().getCountry(),language=Locale.getDefault().getLanguage();
        JSONObject answer=ask(path,data,language.isEmpty()?"en":language,region.length()==2?region:"US");
        if(answer==null)answer=ask(path,data,"en","US");
        if(answer==null)throw new java.io.IOException("Music catalogue unavailable");
        return answer;
    }
    private static JSONObject ask(String path,JSONObject data,String language,String country)throws Exception{
        String origin="https://music.youtube.com",version="1.20260707.12.00";
        HttpURLConnection h=(HttpURLConnection)new URL(origin+"/youtubei/v1/"+path+(path.contains("?")?"&":"?")+"prettyPrint=false").openConnection();
        h.setConnectTimeout(9000);h.setReadTimeout(14000);h.setRequestMethod("POST");
        h.setRequestProperty("User-Agent","Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15");
        h.setRequestProperty("Origin",origin);h.setRequestProperty("X-Youtube-Client-Name","67");h.setRequestProperty("X-Youtube-Client-Version",version);
        Store.put(data,"context",Store.obj("client",Store.obj("clientName","WEB_REMIX","clientVersion",version,"hl",language,"gl",country,"platform","DESKTOP")));
        Store.send(h,data);
        return h.getResponseCode()==400?null:new JSONObject(Store.text(h.getInputStream()));
    }
    /** Every renderer called `name` in the answer, in order */
    static void rows(Object n,String name,List<JSONObject> out){
        if(n instanceof JSONArray a)for(int i=0;i<a.length();i++)rows(a.opt(i),name,out);
        else if(n instanceof JSONObject o){
            JSONObject row=o.optJSONObject(name);
            if(row!=null)out.add(row);else for(Iterator<String> it=o.keys();it.hasNext();)rows(o.opt(it.next()),name,out);
        }
    }
    static List<JSONObject> rows(Object n,String name){List<JSONObject> out=new ArrayList<>();rows(n,name,out);return out;}
    private static JSONObject at(JSONObject o,String... path){for(String key:path)o=o==null?null:o.optJSONObject(key);return o;}
    private static JSONObject column(JSONObject row,int i){
        JSONArray all=row.optJSONArray("flexColumns");
        return all==null?null:at(all.optJSONObject(i),"musicResponsiveListItemFlexColumnRenderer","text");
    }
    private static String cover(JSONObject row){
        JSONObject t=at(row,"thumbnail","musicThumbnailRenderer","thumbnail");JSONArray all=t==null?null:t.optJSONArray("thumbnails");
        return all==null||all.length()==0?"":all.optJSONObject(all.length()-1).optString("url");
    }
    static Song episode(String id,String title,String show,String length,String art){
        int time=0;if(!length.isEmpty())for(String s:length.split(":"))time=time*60+Integer.parseInt(s);
        Song song=new Song("yt-"+id,title,show,"stream",time);song.video=id;song.length=length;song.art=art;song.podcast=true;return song;
    }
    static List<Show> shows(String query)throws Exception{
        List<Show> out=new ArrayList<>();Set<String> seen=new HashSet<>();
        for(JSONObject row:rows(ask("search",Store.obj("query",query,"params","EgWKAQJQAWoKEAkQBRAKEAMQBA%3D%3D")),"musicResponsiveListItemRenderer")){
            JSONObject to=at(row,"navigationEndpoint","browseEndpoint");Show s=new Show();
            s.id=to==null?"":to.optString("browseId");s.name=label(column(row,0),0);s.by=label(column(row,1),0);s.art=cover(row);
            if(s.id.matches("MPSP[A-Za-z0-9_-]{8,80}")&&!s.name.isEmpty()&&seen.add(s.id))out.add(s);
        }
        return out;
    }
    static List<Song> episodes(String query)throws Exception{
        List<Song> out=new ArrayList<>();
        for(JSONObject row:rows(ask("search",Store.obj("query",query,"params","EgWKAQJIAWoKEAkQBRAKEAMQBA%3D%3D")),"musicResponsiveListItemRenderer")){
            JSONObject data=row.optJSONObject("playlistItemData");String id=data==null?"":data.optString("videoId"),title=label(column(row,0),0);
            if(!id.matches("[A-Za-z0-9_-]{11}")||title.isEmpty())continue;
            Song s=episode(id,title,label(column(row,1),-1),"",cover(row));if(!out.contains(s))out.add(s);
        }
        return out;
    }
    /** The show with its next episodes added, newest first */
    static Show load(Show show)throws Exception{
        String more=show.more,page=URLEncoder.encode(more,"UTF-8");
        JSONObject root=more.isEmpty()?ask("browse",Store.obj("browseId",show.id)):ask("browse?ctoken="+page+"&continuation="+page+"&type=next",new JSONObject());
        List<Song> out=new ArrayList<>();
        for(JSONObject row:rows(root,"musicMultiRowListItemRenderer")){
            JSONObject to=at(row,"onTap","watchEndpoint"),time=at(row,"playbackProgress","musicPlaybackProgressRenderer","durationText");
            String id=to==null?"":to.optString("videoId"),title=label(row.optJSONObject("title"),0);
            if(!id.matches("[A-Za-z0-9_-]{11}")||title.isEmpty())continue;
            Song s=episode(id,title,show.name,clock(label(time,-1)),cover(row));s.reason=label(row.optJSONObject("subtitle"),-1);out.add(s);
        }
        List<JSONObject> next=rows(root,"nextContinuationData");String then=next.isEmpty()?"":next.get(0).optString("continuation");
        out.removeAll(show.episodes);
        List<Song> all=new ArrayList<>(show.episodes);all.addAll(out);
        Show full=new Show();full.id=show.id;full.name=show.name;full.by=show.by;full.art=show.art;full.more=then;full.episodes.addAll(all);
        return full;
    }
    private static final java.util.regex.Pattern PART=java.util.regex.Pattern.compile("(\\d+)\\s*([^\\d\\s]*)");
    /** "1 hr 3 min" as "1:03:00", in whatever language it comes. The number that is neither hours nor seconds is minutes. */
    static String clock(String text){
        int h=0,m=0,s=0;
        java.util.regex.Matcher parts=PART.matcher(Normalizer.normalize(text,Normalizer.Form.NFC).replace("שעתיים","2 שע"));
        while(parts.find()){
            int n=Integer.parseInt(parts.group(1));String unit=parts.group(2).toLowerCase(Locale.ROOT);
            if(unit.matches("(h|or|st|u|t|g(?!iâ)|sa|ó|ч|г|ώ|時|时|小|시|ช|घं|س|שע).*"))h=n;
            else if(unit.matches("(s|mp|giâ|с|δ|秒|초|วิ|से|ث|שנ).*"))s=n;
            else m=n;
        }
        return h>0?String.format(Locale.ROOT,"%d:%02d:%02d",h,m,s):m>0||s>0?String.format(Locale.ROOT,"%d:%02d",m,s):"";
    }

    static String label(JSONObject o,int i){
        if(o==null)return "";
        JSONArray a=o.optJSONArray("runs");return a==null||a.length()==0?o.optString("simpleText"):a.optJSONObject(i<0?a.length()-1:i).optString("text");
    }
    static void visit(Object n,List<Song> list,Song seed)throws Exception{
        if(n instanceof JSONArray a){for(int i=0;i<a.length();i++)visit(a.get(i),list,seed);return;}
        if(!(n instanceof JSONObject o))return;
        JSONObject row=o.optJSONObject(seed==null?"musicResponsiveListItemRenderer":"playlistPanelVideoRenderer");
        if(row==null){Iterator<String> it=o.keys();while(it.hasNext())visit(o.get(it.next()),list,seed);return;}
        String id,title,artist,length;JSONObject thumb;
        try{
            if(seed==null){
                id=row.getJSONObject("playlistItemData").getString("videoId");
                JSONArray cols=row.getJSONArray("flexColumns");
                title=label(cols.getJSONObject(0).getJSONObject("musicResponsiveListItemFlexColumnRenderer").getJSONObject("text"),0);
                JSONObject meta=cols.getJSONObject(1).getJSONObject("musicResponsiveListItemFlexColumnRenderer").getJSONObject("text");
                artist=label(meta,0);length=label(meta,-1);
                thumb=row.getJSONObject("thumbnail").getJSONObject("musicThumbnailRenderer").getJSONObject("thumbnail");
            }else{
                id=row.getString("videoId");title=label(row.optJSONObject("title"),0);artist=label(row.optJSONObject("shortBylineText"),0);
                length=label(row.optJSONObject("lengthText"),0);thumb=row.getJSONObject("thumbnail");
            }
        }catch(JSONException missing){return;}
        if(!id.matches("[A-Za-z0-9_-]{11}")||title.isEmpty())return;
        int time=0;
        if(length.matches("[0-9]{1,3}(:[0-9]{2}){1,2}"))for(String s:length.split(":"))time=time*60+Integer.parseInt(s);else length="";
        Song song=new Song("yt-"+id,title,artist,"stream",time);
        song.video=id;song.length=length;
        JSONArray images=thumb.optJSONArray("thumbnails");
        if(images!=null&&images.length()>0)song.art=images.getJSONObject(images.length()-1).optString("url");
        if(seed!=null)song.reason="From "+seed.title+" · "+seed.artist;
        if(!list.contains(song))list.add(song);
    }
    static String clean(String s){return Normalizer.normalize(s.toLowerCase(Locale.ROOT),Normalizer.Form.NFD).replaceAll("[^\\p{L}\\p{N}]","");}
    static List<Song> discover(DiscoveryTaste taste,List<Song> seeds,List<Song> known,Set<String> hidden,boolean wide,List<Song> last)throws Exception{
        List<Future<List<Song>>> jobs=new ArrayList<>();
        for(Song seed:seeds)jobs.add(stationsIO.submit(()->request("",seed)));
        List<List<Song>> stations=new ArrayList<>();
        int successful=0;
        for(Future<List<Song>> job:jobs){
            try{stations.add(job.get());successful++;}
            catch(Exception unavailable){stations.add(Collections.emptyList());}
        }
        if(successful==0)throw new java.io.IOException("No radio stations available");
        return taste.rank(seeds,stations,known,hidden,wide,last);
    }
}
