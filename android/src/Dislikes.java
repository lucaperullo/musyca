package io.github.lucaperullo.musyca;

import java.util.*;

/** What this person doesn't want to hear, and how much. One dislike takes the song away and makes similar ones rarer.
 * More of them, for songs of one artist or of one kind, take that artist or kind away. Songs skipped early count a
 * little, and what the person likes and listens to counts against it. It stays on this phone.
 * Every change makes a new one, so that the one before can be put back. Nothing here knows Android. */
final class Dislikes {
    /** From this weight on, a song is never suggested */
    static final double NEVER=2;
    private static final int SONGS=400,SKIPS=300,KIN=25;

    static final class Entry{
        final String key,title,artist,by,name;
        /** What YouTube plays after it: songs and artists of its kind */
        final Set<String> kin,kinArtists;
        Entry(String key,String title,String artist,Collection<String> kin,Collection<String> kinArtists){
            this.key=key;this.title=title;this.artist=artist;by=who(artist);name=print(title,artist);
            this.kin=new HashSet<>(kin);this.kinArtists=new HashSet<>(kinArtists);
        }
    }
    static final class Skip{
        final String key,by;final long at;
        Skip(String key,String by,long at){this.key=key;this.by=by;this.at=at;}
    }
    final List<Entry> songs;
    final List<Skip> skips;
    /** Artists turned off by hand: how to compare them, and their name */
    final Map<String,String> artists;
    /** How much each artist is liked, from favourites, plays and playlists */
    final Map<String,Double> love;

    Dislikes(){this(List.of(),List.of(),Map.of(),Map.of());}
    Dislikes(List<Entry> songs,List<Skip> skips,Map<String,String> artists,Map<String,Double> love){
        this.songs=songs.size()>SONGS?new ArrayList<>(songs.subList(0,SONGS)):songs;
        this.skips=skips.size()>SKIPS?new ArrayList<>(skips.subList(0,SKIPS)):skips;
        this.artists=artists;this.love=love;
    }
    boolean empty(){return songs.isEmpty()&&artists.isEmpty();}
    boolean contains(String key){for(Entry e:songs)if(e.key.equals(key))return true;return false;}

    static String who(String artist){String by=Mixes.clean(artist);return by.equals("unknownartist")?"":by;}
    private static String print(String title,String artist){return Mixes.clean(title)+"|"+Mixes.clean(artist);}

    Dislikes with(Mixes.Tune s){
        List<Entry> all=new ArrayList<>(songs);all.removeIf(e->e.key.equals(s.key()));
        all.add(0,new Entry(s.key(),s.title(),s.artist(),List.of(),List.of()));
        List<Skip> passed=new ArrayList<>(skips);passed.removeIf(x->x.key.equals(s.key()));
        return new Dislikes(all,passed,artists,love);
    }
    Dislikes without(String key){
        List<Entry> all=new ArrayList<>(songs);all.removeIf(e->e.key.equals(key));
        return new Dislikes(all,skips,artists,love);
    }
    /** With the songs that YouTube finds similar to a disliked one */
    Dislikes learned(String key,List<? extends Mixes.Tune> similar){
        List<Entry> all=new ArrayList<>(songs);
        for(int i=0;i<all.size();i++){
            Entry e=all.get(i);if(!e.key.equals(key))continue;
            Set<String> kin=new HashSet<>(),by=new HashSet<>();
            for(Mixes.Tune s:similar.subList(0,Math.min(KIN,similar.size()))){kin.add(s.key());by.add(who(s.artist()));}
            by.remove(e.by);by.remove("");
            all.set(i,new Entry(e.key,e.title,e.artist,kin,by));
        }
        return new Dislikes(all,skips,artists,love);
    }
    Dislikes off(String artist){
        String by=who(artist);if(by.isEmpty())return this;
        Map<String,String> all=new LinkedHashMap<>(artists);all.put(by,artist);return new Dislikes(songs,skips,all,love);
    }
    Dislikes on(String artist){
        Map<String,String> all=new LinkedHashMap<>(artists);all.remove(who(artist));return new Dislikes(songs,skips,all,love);
    }
    Dislikes skipped(Mixes.Tune s,long at){
        List<Skip> all=new ArrayList<>(skips);all.add(0,new Skip(s.key(),who(s.artist()),at));
        return new Dislikes(songs,all,artists,love);
    }
    Dislikes loving(Map<String,Double> liked){return new Dislikes(songs,skips,artists,liked);}

    /** How unwelcome a song is: 0 is fine, `NEVER` and more is not suggested at all. `now` in seconds */
    double weight(String key,String title,String artist,long now){
        if(songs.isEmpty()&&artists.isEmpty()&&skips.isEmpty())return 0;
        String by=who(artist),name=print(title,artist);
        if(artists.containsKey(by))return Double.POSITIVE_INFINITY;
        double sum=0;
        for(Entry e:songs){
            if(e.key.equals(key)||e.name.equals(name))return Double.POSITIVE_INFINITY;
            if(!by.isEmpty()&&e.by.equals(by))sum+=1;
            else if(e.kin.contains(key))sum+=.7;
            else if(e.kinArtists.contains(by))sum+=.5;
        }
        // A month later a skip counts half. Skips alone make an artist rarer, but don't take it away.
        double passed=0;
        for(Skip x:skips)if(x.key.equals(key)||!by.isEmpty()&&x.by.equals(by))
            passed+=(x.key.equals(key)?.5:.2)*Math.pow(.5,Math.max(0,now-x.at)/(double)Mixes.DAY/30);
        sum+=Math.min(1.2,passed);
        return sum<=0?0:Math.max(0,sum-Math.min(2.5,.3*love.getOrDefault(by,0.0)));
    }
    double weight(Mixes.Tune s){return weight(s.key(),s.title(),s.artist(),System.currentTimeMillis()/1000);}
    boolean never(Mixes.Tune s){return weight(s)>=NEVER;}
    /** Whether nothing by this artist is suggested any more */
    boolean gone(String artist){return weight("","",artist,System.currentTimeMillis()/1000)>=NEVER;}
}
