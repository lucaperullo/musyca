package io.github.lucaperullo.musyca;

import android.content.SharedPreferences;
import java.util.*;
import org.json.*;

// Online logistic regression over the listener's own discovery feedback.
// The household provides seeds; the model and its training events stay on-device.
final class DiscoveryTaste {
    static final String KEY="music.discovery.v1";
    final SharedPreferences prefs;
    final Dislikes dislikes;
    String focus;
    List<Song> history=Collections.emptyList();
    final Map<String,Double> weights=new HashMap<>();
    final List<String> recent=new ArrayList<>(), seeds=new ArrayList<>();
    final Map<String,List<String>> contexts=new HashMap<>();
    enum Signal {LIKE,MORE,SKIP,HIDE,FINISH}

    DiscoveryTaste(Store store){
        prefs=store.prefs;dislikes=store.dislikes;
        try{
            JSONObject data=new JSONObject(prefs.getString(KEY,"{}"));
            JSONObject w=data.optJSONObject("weights");
            if(w!=null)for(Iterator<String> it=w.keys();it.hasNext();){
                String k=it.next();weights.put(k,w.getDouble(k));
            }
            read(data.optJSONArray("recent"),recent);
            read(data.optJSONArray("seeds"),seeds);
            JSONObject c=data.optJSONObject("context");
            if(c!=null)for(Iterator<String> it=c.keys();it.hasNext();){
                String k=it.next();List<String> fields=new ArrayList<>();
                read(c.getJSONArray(k),fields);
                if(fields.size()<=4)contexts.put(k,fields);
            }
        }catch(JSONException invalid){weights.clear();contexts.clear();recent.clear();seeds.clear();}
    }
    static void read(JSONArray rows,List<String> dest){
        if(rows!=null)for(int i=0;i<rows.length();i++)dest.add(rows.optString(i));
    }
    void save(){
        prefs.edit().putString(KEY,Store.obj("weights",new JSONObject(weights),"recent",new JSONArray(recent),
            "seeds",new JSONArray(seeds),"context",new JSONObject(contexts)).toString()).apply();
    }
    static void reset(Store db){db.prefs.edit().remove(KEY).apply();}
    static List<String> features(Song item,Song source,boolean fresh){
        return Arrays.asList("artist:"+Catalog.clean(item.artist),"seed:"+source.video,
            "source:"+Catalog.clean(source.artist),fresh?"new":"familiar");
    }
    double weight(String key){return weights.getOrDefault(key,0.0);}
    double probability(List<String> features){
        double z=0;
        for(String key:features)z+=weight(key);
        return 1/(1+Math.exp(-z));
    }
    static void learn(Store db,Song song,Signal signal){
        if(song.podcast)return;
        if(song==null)return;
        DiscoveryTaste model=new DiscoveryTaste(db);
        List<String> x=model.contexts.get(song.key);
        if(x==null){
            if(signal==Signal.SKIP||signal==Signal.FINISH)return;
            x=List.of("artist:"+Catalog.clean(song.artist));
        }
        double factor=switch(signal){
            case LIKE -> .82;
            case SKIP -> .39;
            case FINISH -> .34;
            default -> 1;
        };
        double y=(signal==Signal.HIDE||signal==Signal.SKIP)?0:1;
        double delta=(y-model.probability(x))*factor;
        model.weights.replaceAll((key,value)->value*.991);
        model.weights.values().removeIf(value->Math.abs(value)<.015);
        double[] rates={.8,.64,.44,.18};
        for(int i=0;i<x.size();i++){
            String field=x.get(i);
            model.weights.put(field,Math.min(2.2,Math.max(-2.2,model.weight(field)+rates[i]*delta)));
        }
        model.save();
    }
    double seedScore(Song song){
        String artist=Catalog.clean(song.artist);
        return .45*(weight("artist:"+artist)+weight("source:"+artist))+weight("seed:"+song.video)
            -(seeds.contains(song.video)?1.1:0);
    }
    static void front(List<String> collection,String value,int size){
        collection.remove(value);collection.add(0,value);
        if(collection.size()>size)collection.remove(collection.size()-1);
    }
    void presented(List<Song> items,List<Song> sources){
        for(int i=Math.min(15,items.size())-1;i>=0;i--){
            Song pick=items.get(i);
            if(pick.seed==null)continue;
            contexts.put(pick.key,features(pick,pick.seed,pick.fresh));
            front(recent,pick.key,120);
        }
        for(Song seed:sources)front(seeds,seed.video,18);
        contexts.keySet().retainAll(recent);save();
    }
    static final class Candidate {
        Song item;
        double score=-Double.MAX_VALUE;
        final Set<String> votes=new HashSet<>();
    }
    List<Song> rank(List<Song> sources,List<List<Song>> stations,List<Song> known,
                    Set<String> hidden,boolean wide,List<Song> previous){
        Set<String> exclude=new HashSet<>(hidden),titles=new HashSet<>(),familiar=new HashSet<>();
        for(Song s:known){exclude.add(s.key);titles.add(signature(s));familiar.add(Catalog.clean(s.artist));}
        for(Song s:sources)exclude.add(s.key);
        for(Song s:history){exclude.add(s.key);titles.add(signature(s));}
        Set<String> recentArtists=new HashSet<>();
        for(Song s:history.subList(Math.max(0,history.size()-6),history.size()))recentArtists.add(Catalog.clean(s.artist));
        Map<String,Candidate> candidates=new LinkedHashMap<>();
        for(int j=0;j<sources.size();j++){
            Song source=sources.get(j);
            List<Song> station=stations.get(j);
            for(int i=0;i<station.size();i++){
                Song s=station.get(i);
                String artist=Catalog.clean(s.artist);
                boolean fresh=!familiar.contains(artist);
                if(s.seconds<40||s.seconds>=1200||s.title.isEmpty()||artist.isEmpty()||exclude.contains(s.key)
                        ||recentArtists.contains(artist)||titles.contains(signature(s))||wide&&!fresh||dislikes.never(s))continue;
                Candidate c=candidates.computeIfAbsent(s.key,id->new Candidate());
                if(!c.votes.add(source.key))continue;
                double score=score(s,source,i,fresh)-(previous.contains(s)?1:0);
                if(score>c.score){s.seed=source;s.fresh=fresh;c.score=score;c.item=s;}
            }
        }
        List<Song> picks=new ArrayList<>();
        Map<String,Integer> exposure=new HashMap<>();
        while(!candidates.isEmpty()&&picks.size()<30){
            boolean explore=picks.size()%3==2;
            Candidate top=Collections.max(candidates.values(),Comparator.comparingDouble(c->
                c.score+Math.log(c.votes.size())*.54-.28*exposure.getOrDefault(c.item.seed.key,0)
                    -(explore&&!c.item.fresh?10:0)));
            Song s=top.item;
            String name=Catalog.clean(s.artist);
            s.reason=top.votes.size()>1?"Matched "+top.votes.size()+" of your picks · "+s.seed.title:
                (s.fresh?"New artist · ": "Similar to ")+s.seed.title+" · "+s.seed.artist;
            picks.add(s);
            exposure.merge(s.seed.key,1,Integer::sum);
            candidates.values().removeIf(c->Catalog.clean(c.item.artist).equals(name));
        }
        return picks;
    }
    private double score(Song s,Song source,int place,boolean fresh){
        return 2.2*probability(features(s,source,fresh))+1.3/(1+.12*place)+(fresh?.15:0)
            +(source.key.equals(focus)?1.45:0)-(recent.contains(s.key)?1.6:0)
            -1.3*Math.min(3,dislikes.weight(s));
    }
    /** Every song of these stations, the best first. Unlike `rank`, songs the listener knows stay in. */
    List<Song> ordered(List<Song> sources,List<List<Song>> stations,List<Song> known,Set<String> hidden){
        Set<String> familiar=new HashSet<>();for(Song s:known)familiar.add(Catalog.clean(s.artist));
        Map<String,Candidate> candidates=new LinkedHashMap<>();
        for(int j=0;j<sources.size();j++){
            Song source=sources.get(j);
            List<Song> station=stations.get(j);if(station==null)continue;
            for(int i=0;i<station.size();i++){
                Song s=station.get(i);
                if(s.seconds<40||s.seconds>1200||s.title.isEmpty()||s.artist.isEmpty()||hidden.contains(s.key)||dislikes.never(s))continue;
                Candidate c=candidates.computeIfAbsent(s.key,id->new Candidate());
                if(!c.votes.add(source.key))continue;
                boolean fresh=!familiar.contains(Catalog.clean(s.artist));
                double score=score(s,source,i,fresh);
                if(score>c.score){s.seed=source;s.fresh=fresh;c.score=score;c.item=s;}
            }
        }
        List<Candidate> all=new ArrayList<>(candidates.values());
        all.sort(Comparator.comparingDouble((Candidate c)->c.score+Math.log(c.votes.size())*.54).reversed());
        List<Song> out=new ArrayList<>();Set<String> titles=new HashSet<>();
        for(Candidate c:all)if(titles.add(signature(c.item)))out.add(c.item);
        return out;
    }
    static String signature(Song s){return Catalog.clean(s.title)+"|"+Catalog.clean(s.artist);}
}
