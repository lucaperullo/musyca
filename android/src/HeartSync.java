package io.github.lucaperullo.musyca;

import java.util.*;
import java.util.concurrent.*;
import org.json.*;

// Apply edits immediately, persist before sending, and merge late replies under newer edits.
final class HeartSync {
    final Playback owner;
    final Store store;
    final ExecutorService sender=Executors.newSingleThreadExecutor();
    final List<JSONObject> outbox=new ArrayList<>();
    boolean busy,closed;
    long version;
    JSONObject aliases=new JSONObject();
    String key(String id){return aliases.optString(id,id);}
    boolean contains(Song song){
        String canonical=key(song.key);
        for(Song item:store.hearts)if(canonical.equals(key(item.key)))return true;
        return false;
    }
    long watchVersion(){return store.prefs.contains("heartAliases")?version:-1;}
    Runnable onChange;
    java.util.function.BiConsumer<Song,Boolean> remoteChange;

    HeartSync(Playback service) {
        owner=service;store=service.db;
        version=store.prefs.getLong("sharedHeartVersion",-1);
        try{
            aliases=new JSONObject(store.prefs.getString("heartAliases","{}"));
            JSONArray saved=new JSONArray(store.prefs.getString("heartOutbox","[]"));
            for(int i=0;i<saved.length();i++)outbox.add(saved.getJSONObject(i));
        }catch(JSONException bad){throw new IllegalStateException("Cannot load pending favourites",bad);}
        // A new home hasn't had any of them yet.
        store.firstPaired=this::unsynced;
    }
    /** As never synced: the next home gets all of them */
    void unsynced(){version=-1;aliases=new JSONObject();outbox.clear();busy=false;persist();}
    void close(){closed=true;sender.shutdownNow();}
    void persist(){
        store.prefs.edit().putString("hearts",Song.array(store.hearts).toString())
            .putString("heartAliases",aliases.toString()).putLong("sharedHeartVersion",version)
            .putString("heartOutbox",new JSONArray(outbox).toString()).apply();
    }
    boolean toggle(Song song){
        String id=key(song.key);
        boolean liked=!store.hearts.removeIf(s->id.equals(key(s.key)));
        if(liked)store.hearts.add(0,song);
        outbox.removeIf(e->id.equals(key(e.optJSONObject("song").optString("key"))));
        outbox.add(Store.obj("id",UUID.randomUUID().toString(),"liked",liked,"song",song.json()));
        persist();
        flush();
        return liked;
    }
    void flush(){
        if(closed||busy||!store.online||version>=0&&outbox.isEmpty())return;
        busy=true;
        List<JSONObject> edits=new ArrayList<>(outbox);
        JSONObject request=Store.obj("changes",new JSONArray(edits));
        if(version<0)Store.put(request,"imports",Song.array(store.hearts));
        int era=store.era;
        sender.execute(()->{
            try{
                JSONObject answer=new JSONObject(store.home("hearts",request,null));
                owner.handler.post(()->{
                    if(era!=store.era)return;
                    busy=false;
                    if(!closed&&accept(answer,edits))flush();
                });
            }catch(Exception e){owner.handler.post(()->{if(era==store.era)busy=false;});}
        });
    }
    void observe(JSONObject room){
        if(version>=0&&room.optLong("heartVersion",-1)>watchVersion())accept(room,Collections.emptyList());
        flush();
    }
    boolean accept(JSONObject answer,List<JSONObject> ack){
        try{
            long incoming=answer.getLong("heartVersion");
            boolean remapped=false;
            if(incoming>=version&&answer.optJSONObject("heartAliases")!=null){
                JSONObject next=answer.optJSONObject("heartAliases");
                remapped=!next.toString().equals(aliases.toString());
                aliases=next;
            }
            List<Song> merged=incoming>=version?Song.read(answer.getJSONArray("hearts")):new ArrayList<>(store.hearts);
            outbox.removeAll(ack);
            for(JSONObject edit:outbox){
                Song song=new Song(edit.getJSONObject("song"));
                merged.removeIf(s->key(song.key).equals(key(s.key)));if(edit.getBoolean("liked"))merged.add(0,song);
            }
            boolean changed=!merged.equals(store.hearts);
            if(changed&&version>=0&&remoteChange!=null){
                Song delta=null;boolean added=false;
                for(Song song:merged)if(!store.hearts.contains(song)){delta=song;added=true;break;}
                if(delta==null)for(Song song:store.hearts)if(!merged.contains(song)){delta=song;break;}
                if(delta!=null)remoteChange.accept(delta,added);
            }
            version=Math.max(version,incoming);
            store.hearts.clear();store.hearts.addAll(merged);persist();
            if((changed||remapped)&&onChange!=null)onChange.run();
            return true;
        }catch(Exception e){
            android.util.Log.w("Favourites","Unable to merge the latest favourites");
            return false;
        }
    }
}
