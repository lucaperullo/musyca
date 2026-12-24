package io.github.lucaperullo.musyca;

import java.time.*;
import java.util.*;
import java.util.concurrent.*;

/** Where the rules of Mixes meet the catalogue: what was played goes in, playlists come out. */
final class Maker {
    static Mixes.Book<Song> book(Store db){
        List<Mixes.Play<Song>> plays=new ArrayList<>();
        for(Store.Played p:db.plays){Song s=p.song!=null?p.song:db.song(p.key);if(s!=null&&!s.podcast)plays.add(new Mixes.Play<>(s,p.at,p.done));}
        List<Song> liked=new ArrayList<>(db.hearts),listed=new ArrayList<>(),others=new ArrayList<>(db.files);
        for(Mix m:db.mixes)listed.addAll(m.songs);
        liked.removeIf(s->s.podcast);listed.removeIf(s->s.podcast);
        // A favourite may always appear, whatever its artist.
        Set<String> out=new HashSet<>(db.hidden);
        for(Mixes.Play<Song> p:plays)if(db.unwelcome(p.song))out.add(p.song.key);
        for(List<Song> all:List.of(listed,others))for(Song s:all)if(db.unwelcome(s))out.add(s.key);
        return new Mixes.Book<>(plays,liked,listed,others,out,System.currentTimeMillis()/1000,ZoneId.systemDefault());
    }
    /** The stations of these songs, three at a time; null where one couldn't be had */
    static List<List<Song>> stations(List<Song> seeds){
        List<Future<List<Song>>> jobs=new ArrayList<>();
        for(Song seed:seeds)jobs.add(Catalog.stationsIO.submit(()->{
            Song from=seed;
            if(!from.online()){
                // A file has no station of its own. The catalogue's song of the same name has one.
                List<Song> found=Catalog.request(seed.title+" "+seed.artist,null);
                if(found.isEmpty())return null;
                from=found.get(0);
            }
            return Catalog.request("",from);
        }));
        List<List<Song>> out=new ArrayList<>();
        for(Future<List<Song>> job:jobs){
            try{out.add(job.get());}catch(Exception unavailable){out.add(null);}
        }
        return out;
    }
    private static final class Online implements Mixes.Net<Song>{
        final DiscoveryTaste taste;final List<Song> known;final Set<String> hidden;
        Online(DiscoveryTaste taste,List<Song> known,Set<String> hidden){this.taste=taste;this.known=known;this.hidden=hidden;}
        public List<List<Song>> stations(List<Song> seeds){return Maker.stations(seeds);}
        public List<Song> ordered(List<Song> seeds,List<List<Song>> stations){return taste.ordered(seeds,stations,known,hidden);}
        public List<Song> unknown(List<Song> seeds,List<List<Song>> stations){return taste.rank(seeds,stations,known,hidden,true,Collections.emptyList());}
    }

    /** Once a day, or one playlist again when asked for it. Never in the way. */
    static void make(Playback p,String only){
        Store db=p.db;
        String day=LocalDate.now().toString();
        int used=day.equals(db.prefs.getString("askedDay",""))?db.prefs.getInt("asked",0):0;
        if(p.making||only==null&&(day.equals(db.prefs.getString("madeDay",""))||used>=Mixes.REQUESTS))return;
        db.weigh();
        Mixes.Book<Song> book=book(db);
        if(!book.anything()){
            // Without a favourite or a play nobody sees any of it.
            if(!db.made.isEmpty()){db.made.clear();db.saveMade();if(p.madeChanged!=null)p.madeChanged.run();}
            return;
        }
        List<Song> known=new ArrayList<>(book.songs.values());known.addAll(db.hearts);known.addAll(db.files);known.addAll(db.recent);
        for(Mix m:db.mixes)known.addAll(m.songs);
        List<Mixes.Shelf<Song>> old=new ArrayList<>();
        for(Store.Made m:db.made)old.add(new Mixes.Shelf<>(m.id,m.name,m.detail,new ArrayList<>(m.songs),m.made));
        Online net=new Online(new DiscoveryTaste(db),known,new HashSet<>(db.hidden));
        int hour=LocalTime.now().getHour(),budget=only==null?Mixes.REQUESTS-used:Mixes.REQUESTS;
        p.making=true;if(p.madeChanged!=null)p.madeChanged.run();
        new Thread(()->{
            android.os.Process.setThreadPriority(android.os.Process.THREAD_PRIORITY_BACKGROUND);
            Mixes.Result<Song> result=null;
            try{result=Mixes.build(book,net,old,hour,budget,only,new Random());}
            catch(RuntimeException e){android.util.Log.w("Made","Couldn’t make the playlists",e);}
            Mixes.Result<Song> done=result;
            p.handler.post(()->{
                p.making=false;
                if(done!=null){
                    db.made.clear();
                    for(Mixes.Shelf<Song> s:done.shelves)db.made.add(new Store.Made(s.id,s.name,s.why,s.made,s.songs));
                    db.saveMade();
                    if(only==null){
                        android.content.SharedPreferences.Editor e=db.prefs.edit().putString("askedDay",day).putInt("asked",used+done.requests);
                        if(done.reached())e.putString("madeDay",day);
                        e.apply();
                    }else if(!done.reached())p.problem("Couldn’t make new songs","Check your connection and try again.");
                }
                if(p.madeChanged!=null)p.madeChanged.run();
            });
        },"Made for you").start();
    }
}
