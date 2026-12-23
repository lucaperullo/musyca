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
