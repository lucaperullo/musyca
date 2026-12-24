package io.github.lucaperullo.musyca;

import java.text.Normalizer;
import java.util.*;
import java.util.regex.Pattern;

/** The online version of a song that only the home has, or another upload of one that YouTube refuses.
 * Nothing here knows Android. */
final class StandIn {
    /** Another recording, even under the same name */
    private static final Set<String> VERSIONS=Set.of("live","remix","acoustic","instrumental","karaoke","cover","slowed","sped","nightcore","demo","edit");
    private static final Set<String> FILLERS=Set.of("feat","ft","featuring","with","the","a","and","e","official","video","audio","prod","by");
    private static final Pattern MARKS=Pattern.compile("[\\p{M}'’]"),GAPS=Pattern.compile("[^\\p{L}\\p{N}]+"),
        EXTRA=Pattern.compile("\\s*[(\\[].*?[)\\]]|\\s+(feat|ft)\\.?\\s.*$",Pattern.CASE_INSENSITIVE);

    private static Set<String> words(String text){
        String plain=MARKS.matcher(Normalizer.normalize(text,Normalizer.Form.NFD)).replaceAll("").toLowerCase(Locale.ROOT);
        Set<String> out=new HashSet<>(Arrays.asList(GAPS.split(plain)));out.remove("");return out;
    }
    private static Set<String> less(Set<String> words){Set<String> out=new HashSet<>(words);out.removeAll(FILLERS);return out;}
    /** The title without what stands in brackets or after "feat." */
    private static Set<String> core(String title){
        Set<String> found=less(words(EXTRA.matcher(title).replaceAll("")));
        return found.isEmpty()?words(title):found;
    }
    private static Set<String> version(String title){Set<String> out=words(title);out.retainAll(VERSIONS);return out;}
    private static String artist(Mixes.Tune s){return s.artist().equals("Unknown artist")?"":s.artist();}

    static String query(Mixes.Tune s){return (s.title()+" "+artist(s)).trim();}

    /** The first result that is this recording: title, artist and length have to agree. Null if none is. */
    static <T extends Mixes.Tune> T pick(Mixes.Tune song,List<T> results){
        Set<String> mine=words(song.title()+" "+artist(song));
        for(T other:results){
            Set<String> theirs=words(other.title()+" "+other.artist());
            if(!theirs.containsAll(core(song.title()))||!mine.containsAll(core(other.title()))||!version(song.title()).equals(version(other.title())))continue;
            boolean known=!Collections.disjoint(less(words(other.artist())),mine);
            if(!known&&!artist(song).isEmpty())continue;
            boolean fits=song.seconds()>0&&other.seconds()>0?Math.abs(song.seconds()-other.seconds())<=(known?12:3):known;
            if(fits)return other;
        }
        return null;
    }
    private StandIn(){}
}
