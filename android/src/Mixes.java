package io.github.lucaperullo.musyca;

import java.text.Normalizer;
import java.time.*;
import java.util.*;

// The rules of "Made for you" and of a new playlist. Nothing here knows Android: it runs on a desktop as well.
final class Mixes {
    interface Tune{String key();String artist();String title();double seconds();}
    static final class Play<T>{
        final T song;final long at;final boolean done;
        Play(T song,long at,boolean done){this.song=song;this.at=at;this.done=done;}
    }
    /** One made playlist */
    static final class Shelf<T>{
        final String id,name,why;final List<T> songs;final long made;
        Shelf(String id,String name,String why,List<T> songs,long made){this.id=id;this.name=name;this.why=why;this.songs=songs;this.made=made;}
    }
    /** What the rules need from the music catalogue and from what Discover has learned */
    interface Net<T>{
        /** The station of each seed, null where it couldn't be had */
        List<List<T>> stations(List<T> seeds);
        /** Every song of these stations, the best first */
        List<T> ordered(List<T> seeds,List<List<T>> stations);
        /** Discover's picks by artists who aren't known yet */
        List<T> unknown(List<T> seeds,List<List<T>> stations);
    }
    static final int KEPT=2000,SHELVES=7,SMALLEST=12,LARGEST=25,REPEAT=30,REQUESTS=12;
    /** How the day's station requests are shared out */
    static final int FOR_ARTISTS=6,FOR_NEW=4,FOR_PART=2;
    static final long DAY=86400;
    static final String[] PARTS={"mornings","afternoons","evenings","nights"},MOODS={"Morning mix","Afternoon mix","Evening mix","Night mix"};

    private static final java.util.regex.Pattern OTHER=java.util.regex.Pattern.compile("[^\\p{L}\\p{N}]");
    static String clean(String s){return OTHER.matcher(Normalizer.normalize(s.toLowerCase(Locale.ROOT),Normalizer.Form.NFD)).replaceAll("");}
    static String signature(Tune s){return clean(s.title())+"|"+clean(s.artist());}
    private static boolean named(String artist){return !artist.isEmpty()&&!artist.equals("unknownartist");}
    /** Heard enough to count: half a minute, or half of it */
    static boolean counts(long heard,long length){return heard>=30000||length>0&&heard*2>=length;}
    static boolean done(long heard,long length){return length>0&&heard>=.85*length;}
    static boolean fits(Tune s){return s.seconds()>=40&&s.seconds()<=1200;}
    /** 0 morning, 1 afternoon, 2 evening, 3 night */
    static int part(int hour){return hour>=5&&hour<11?0:hour>=11&&hour<17?1:hour>=17&&hour<23?2:3;}
    static <T extends Tune> boolean matches(T s,String query){return (s.title()+" "+s.artist()).toLowerCase(Locale.ROOT).contains(query.toLowerCase(Locale.ROOT));}

    /** The first `n` that aren't ruled out, each once */
    static <T extends Tune> List<T> pick(List<T> ranked,Set<String> exclude,int n){
        List<T> out=new ArrayList<>();Set<String> seen=new HashSet<>(exclude);
        for(T s:ranked){if(out.size()>=n)break;if(seen.add(s.key()))out.add(s);}
        return out;
    }
    /** A song for each mix's cover, no picture twice: the first one whose picture no earlier mix took */
    static <T> List<T> covers(List<List<T>> mixes,java.util.function.Function<T,String> picture){
        List<T> out=new ArrayList<>();Set<String> used=new HashSet<>();
        for(List<T> songs:mixes){
            T face=songs.isEmpty()?null:songs.get(0);
            for(T s:songs)if(!used.contains(picture.apply(s))){face=s;break;}
            if(face!=null)used.add(picture.apply(face));
            out.add(face);
        }
        return out;
    }
    /** The name a new playlist gets when none is typed */
    static <T extends Tune> String proposal(List<T> chosen,int hour){
        if(chosen.isEmpty())return MOODS[part(hour)];
        Map<String,Integer> count=new LinkedHashMap<>();Map<String,String> names=new HashMap<>();
        for(T s:chosen){String a=clean(s.artist());if(!named(a))continue;count.merge(a,1,Integer::sum);names.putIfAbsent(a,s.artist());}
        String top=null;for(String a:count.keySet())if(top==null||count.get(a)>count.get(top))top=a;
        if(top==null)return MOODS[part(hour)];
        return count.get(top)==chosen.size()?names.get(top):names.get(top)+" and more";
    }

    /** Known and new songs, one to two, starting with a known one; the same artist twice in a row only if there is no other way */
    static <T extends Tune> List<T> arrange(List<T> known,List<T> fresh){
        List<T> first=new ArrayList<>(known),second=new ArrayList<>(fresh),out=new ArrayList<>();
        String before=null;
        while(!first.isEmpty()||!second.isEmpty()){
            List<T> due=out.size()%3==0?first:second,other=due==first?second:first;
            if(due.isEmpty()){due=other;other=new ArrayList<>();}
            int at=otherThan(due,before);
            if(at<0&&otherThan(other,before)>=0){due=other;at=otherThan(due,before);}
            T song=due.remove(Math.max(0,at));
            before=clean(song.artist());out.add(song);
        }
        return out;
    }
    private static <T extends Tune> int otherThan(List<T> songs,String artist){
        for(int i=0;i<songs.size();i++)if(!clean(songs.get(i).artist()).equals(artist))return i;
        return -1;
    }

    /** What the person likes, out of their favourites, their playlists and what they played */
    static final class Book<T extends Tune>{
        final long now;final ZoneId zone;
        /** Every song of theirs that may appear: not hidden, and neither a jingle nor an hour */
        final Map<String,T> songs=new LinkedHashMap<>();
        final Map<String,List<Play<T>>> plays=new HashMap<>();
        final Set<String> favourites=new HashSet<>();
        private final Map<String,Double> score=new HashMap<>();
        private final boolean anything;
        Book(List<Play<T>> history,List<T> liked,List<T> listed,List<T> others,Set<String> hidden,long now,ZoneId zone){
            this.now=now;this.zone=zone;anything=!history.isEmpty()||!liked.isEmpty();
            Set<String> own=new HashSet<>();
            for(T s:liked)if(take(s,hidden))favourites.add(s.key());
            for(Play<T> p:history)if(take(p.song,hidden))plays.computeIfAbsent(p.song.key(),k->new ArrayList<>()).add(p);
            for(T s:listed)if(take(s,hidden))own.add(s.key());
            for(T s:others)take(s,hidden);
            for(String key:songs.keySet()){
                double sum=(favourites.contains(key)?3:0)+(own.contains(key)?.7:0);
                for(Play<T> p:of(key))sum+=(p.done?1.2:.6)*Math.exp(-Math.max(0,now-p.at)/(double)DAY/21);
                score.put(key,sum);
            }
        }
        private boolean take(T s,Set<String> hidden){
            if(hidden.contains(s.key())||!fits(s))return false;
            songs.putIfAbsent(s.key(),s);return true;
        }
        /** Without a single favourite or play, nothing is made */
        boolean anything(){return anything;}
        private List<Play<T>> of(String key){return plays.getOrDefault(key,Collections.emptyList());}
        double affinity(String key){return score.getOrDefault(key,0.0);}
        private long last(String key){long at=0;for(Play<T> p:of(key))at=Math.max(at,p.at);return at;}
        private Comparator<T> liked(){return Comparator.comparingDouble((T s)->affinity(s.key())).reversed();}
        private static <E> List<E> first(List<E> list,int n){return new ArrayList<>(list.subList(0,Math.min(n,list.size())));}
        private List<T> found(Set<String> keys){List<T> out=new ArrayList<>();for(String key:keys)out.add(songs.get(key));return out;}
        /** The songs they like most */
        List<T> top(int n){
            List<T> out=new ArrayList<>();for(T s:songs.values())if(affinity(s.key())>0)out.add(s);
            out.sort(liked());return first(out,n);
        }
        List<T> by(String artist){
            List<T> out=new ArrayList<>();for(T s:songs.values())if(clean(s.artist()).equals(artist))out.add(s);
            out.sort(liked());return out;
        }
        /** The three artists they like most, if they like them enough */
        List<String> artists(){
            Map<String,Double> sum=new LinkedHashMap<>();
            for(T s:songs.values()){String a=clean(s.artist());if(named(a))sum.merge(a,Math.min(4,affinity(s.key())),Double::sum);}
            List<String> out=new ArrayList<>();for(String a:sum.keySet())if(sum.get(a)>=3)out.add(a);
            out.sort(Comparator.comparingDouble((String a)->sum.get(a)).reversed());
            return first(out,3);
        }
        /** How much each artist is liked, 12 at most */
        Map<String,Double> love(){
            Map<String,Double> sum=new HashMap<>();
            for(T s:songs.values()){String a=clean(s.artist());double liked=affinity(s.key());if(named(a)&&liked>0)sum.merge(a,Math.min(4,liked),(x,y)->Math.min(12,x+y));}
            return sum;
        }
        List<T> onRepeat(){
            Map<String,Integer> count=new HashMap<>();
            for(String key:plays.keySet()){int n=0;for(Play<T> p:of(key))if(p.at>now-30*DAY)n++;if(n>=2)count.put(key,n);}
            if(count.size()<8)return new ArrayList<>();
            List<T> out=found(count.keySet());
            out.sort(Comparator.comparingInt((T s)->count.get(s.key())).thenComparingLong(s->last(s.key())).reversed());
            return first(out,REPEAT);
        }
        List<T> backToThese(){
            List<T> out=new ArrayList<>();
            // Only what is known to have been heard long ago: a song never written down may have been on yesterday.
            for(T s:songs.values())if((favourites.contains(s.key())||of(s.key()).size()>=3)&&last(s.key())>0&&last(s.key())<now-45*DAY)out.add(s);
            if(out.size()<8)return new ArrayList<>();
            out.sort(Comparator.comparing((T s)->!favourites.contains(s.key())).thenComparingInt(s->-of(s.key()).size()).thenComparingLong(s->last(s.key())));
            return first(out,LARGEST);
        }
        /** Songs that are played twice or more at this time of day, and mostly then */
        List<T> at(int part){
            Map<String,Integer> then=new HashMap<>();
            for(String key:plays.keySet()){
                int n=0;for(Play<T> p:of(key))if(Mixes.part(Instant.ofEpochSecond(p.at).atZone(zone).getHour())==part)n++;
                if(n>=2&&n*2>=of(key).size())then.put(key,n);
            }
            List<T> out=found(then.keySet());
            out.sort(Comparator.comparingInt((T s)->then.get(s.key())).reversed().thenComparing(liked()));
            return first(out,LARGEST);
        }
    }

    /** One third songs the person already has, the rest new; at most 5 by the artist, 2 by anyone else */
    static <T extends Tune> List<T> compose(String artist,List<T> familiar,List<T> fresh,Set<String> last){
        List<T> unheard=new ArrayList<>(fresh);
        unheard.sort(Comparator.comparing(s->last.contains(s.key())));
        List<T> known=new ArrayList<>(),added=new ArrayList<>();Set<String> seen=new HashSet<>();Map<String,Integer> by=new HashMap<>();
        Iterator<T> own=familiar.iterator(),next=unheard.iterator();
        while(known.size()+added.size()<LARGEST){
            T song=(known.size()+added.size())%3==0?allowed(own,artist,seen,by):null;
            if(song!=null){known.add(song);continue;}
            song=allowed(next,artist,seen,by);
            if(song==null)break;
            added.add(song);
        }
        return known.size()+added.size()<SMALLEST?new ArrayList<>():arrange(known,added);
    }
    private static <T extends Tune> T allowed(Iterator<T> from,String artist,Set<String> seen,Map<String,Integer> by){
        while(from.hasNext()){
            T s=from.next();String a=clean(s.artist());
            if(by.getOrDefault(a,0)>=(a.equals(artist)?5:2)||!fits(s)||!seen.add(signature(s)))continue;
            by.merge(a,1,Integer::sum);return s;
        }
        return null;
    }

    /** A run of the maker: what it made, what it asked for, and whether the catalogue answered at all */
    static final class Result<T>{
        final List<Shelf<T>> shelves=new ArrayList<>();
        int requests,answers;
        boolean reached(){return requests==0||answers>0;}
    }
    private static final class Run<T extends Tune>{
        final Net<T> net;final Result<T> result=new Result<>();final int budget;
        /** Each song is asked for only once; null when its station couldn't be had */
        private final Map<String,List<T>> answered=new HashMap<>();
        final List<T> seeds=new ArrayList<>();final List<List<T>> stations=new ArrayList<>();
        Run(Net<T> net,int budget){this.net=net;this.budget=budget;}
        /** Asks for at most `allowed` of these that haven't been asked for. Those that have a station go into `had`. */
        void ask(List<T> wanted,int allowed,List<T> had,List<List<T>> answers){
            List<T> asked=new ArrayList<>();
            for(T s:wanted)if(!answered.containsKey(s.key())&&asked.size()<allowed&&result.requests+asked.size()<budget)asked.add(s);
            if(!asked.isEmpty()){
                List<List<T>> got=net.stations(asked);result.requests+=asked.size();
                for(int i=0;i<asked.size();i++){
                    List<T> station=got.get(i);if(station!=null&&station.isEmpty())station=null;
                    answered.put(asked.get(i).key(),station);
                    if(station!=null){result.answers++;seeds.add(asked.get(i));stations.add(station);}
                }
            }
            for(T s:wanted)if(answered.get(s.key())!=null){had.add(s);answers.add(answered.get(s.key()));}
        }
    }
    private static <T> Shelf<T> find(List<Shelf<T>> shelves,String id){
        for(Shelf<T> s:shelves)if(s.id.equals(id))return s;
        return null;
    }
    /** Lists that need no catalogue */
    private static boolean local(String id){return id.equals("repeat")||id.equals("back");}

    /** Makes the shelf, or only the playlist `only` of it. What can't be made now stays as it was. */
    static <T extends Tune> Result<T> build(Book<T> book,Net<T> net,List<Shelf<T>> old,int hour,int budget,String only,Random random){
        Run<T> run=new Run<>(net,budget);Result<T> out=run.result;
        if(!book.anything())return out;
        Map<String,Shelf<T>> made=new LinkedHashMap<>();

        if(only==null||only.equals("repeat")){
            List<T> songs=book.onRepeat();
            if(!songs.isEmpty())made.put("repeat",new Shelf<>("repeat","On repeat","What you play most right now",arrange(songs,new ArrayList<>()),book.now));
        }
        int forArtists=0;
        for(String artist:book.artists()){
            String id="artist:"+artist;if(only!=null&&!only.equals(id))continue;
            List<T> theirs=book.by(artist),had=new ArrayList<>();List<List<T>> answers=new ArrayList<>();
            int before=out.requests;
            run.ask(theirs.subList(0,Math.min(2,theirs.size())),FOR_ARTISTS-forArtists,had,answers);
            forArtists+=out.requests-before;
            Shelf<T> kept=find(old,id);
            if(had.isEmpty()){if(kept!=null)made.put(id,kept);continue;}
            List<T> familiar=new ArrayList<>(theirs),fresh=new ArrayList<>();
            Set<String> mine=new HashSet<>();for(T s:book.songs.values())mine.add(signature(s));
            for(T s:net.ordered(had,answers)){
                if(book.songs.containsKey(s.key()))familiar.add(book.songs.get(s.key()));
                else if(!mine.contains(signature(s)))fresh.add(s);
            }
            Set<String> last=new HashSet<>();
            if(kept!=null&&only!=null)for(T s:kept.songs)last.add(s.key());
            String name=theirs.get(0).artist();
            List<T> songs=compose(artist,familiar,fresh,last);
            if(!songs.isEmpty())made.put(id,new Shelf<>(id,name+" and more","Because you like "+name,songs,book.now));
        }
        if(only==null||only.equals("new")){
            // The stations asked for already count too; a few more bring in other sides.
            Set<String> taken=new HashSet<>();for(T s:run.seeds)taken.add(clean(s.artist()));
            List<T> more=new ArrayList<>();
            for(T s:book.top(60))if(more.size()<FOR_NEW&&taken.add(clean(s.artist())))more.add(s);
            run.ask(more,FOR_NEW,new ArrayList<>(),new ArrayList<>());
            if(!run.seeds.isEmpty()){
                List<T> songs=new ArrayList<>();
                for(T s:net.unknown(run.seeds,run.stations))if(fits(s)&&songs.size()<LARGEST)songs.add(s);
                if(songs.size()>=SMALLEST)made.put("new",new Shelf<>("new","New for you","Artists you don’t know yet",arrange(new ArrayList<>(),songs),book.now));
            }else if(find(old,"new")!=null)made.put("new",find(old,"new"));
        }
        if(only==null||only.equals("back")){
            List<T> songs=book.backToThese();
            if(!songs.isEmpty())made.put("back",new Shelf<>("back","Back to these","You liked these and haven’t heard them lately",arrange(songs,new ArrayList<>()),book.now));
        }
        int hourPart=part(hour);
        List<T> then=book.at(hourPart);
        if(then.size()>=8&&(only==null||only.equals("part"))){
            List<T> fresh=new ArrayList<>(),known=new ArrayList<>(then);boolean failed=false;
            if(then.size()<LARGEST){
                List<T> from=new ArrayList<>(then),had=new ArrayList<>();List<List<T>> answers=new ArrayList<>();
                Collections.shuffle(from,random);
                run.ask(from.subList(0,2),FOR_PART,had,answers);
                failed=had.isEmpty();
                if(!failed){
                    Set<String> seen=new HashSet<>(),keys=new HashSet<>();for(T s:then){seen.add(signature(s));keys.add(s.key());}
                    for(T s:net.ordered(had,answers)){
                        if(known.size()+fresh.size()>=LARGEST)break;
                        if(!fits(s)||keys.contains(s.key())||!seen.add(signature(s)))continue;
                        T mine=book.songs.get(s.key());
                        if(mine!=null)known.add(mine);else fresh.add(s);
                    }
                }
            }
            if(known.size()+fresh.size()>=SMALLEST)made.put("part",new Shelf<>("part","Your "+PARTS[hourPart],"What you play at this time",arrange(known,fresh),book.now));
            else if(failed&&find(old,"part")!=null)made.put("part",find(old,"part"));
        }

        if(only!=null){
            Shelf<T> one=made.get(only);
            for(Shelf<T> s:old)if(!s.id.equals(only))out.shelves.add(s);else if(one!=null)out.shelves.add(one);else if(!out.reached())out.shelves.add(s);
            if(one!=null&&find(old,only)==null)out.shelves.add(one);
            return out;
        }
        // Without the catalogue the old ones stay, and only those that need none are new.
        if(!out.reached()){
            made.keySet().removeIf(id->!local(id));
            for(Shelf<T> s:old)if(!local(s.id))made.put(s.id,s);
        }
        List<String> order=new ArrayList<>();order.add("repeat");
        for(String id:made.keySet())if(id.startsWith("artist:"))order.add(id);
        order.add("new");order.add("back");order.add("part");
        for(String id:order)if(made.containsKey(id)&&out.shelves.size()<SHELVES)out.shelves.add(made.get(id));
        return out;
    }
}
