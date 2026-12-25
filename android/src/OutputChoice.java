package io.github.lucaperullo.musyca;

/** Where newly picked music plays. The home's speakers are the first choice, unless there is a reason to stay on
 *  this phone. The same rules as in the iPhone app; nothing of Android here, so that they can be checked. */
final class OutputChoice {
    /** That long after the last sound here, a choice made by hand counts no more */
    static final long PATIENCE=30*60000L;
    /** This phone was picked as the output by hand, rather than by a home that came by */
    boolean byHand;
    /** When music was last heard on this phone */
    long heard;
    boolean fresh(long now){return now-heard<PATIENCE;}
    /** `here`: this phone is the output. `personal`: headphones or a car, the music is meant for one person. */
    boolean goesHome(boolean here,boolean online,boolean homePlays,boolean playsHere,boolean personal,long now){
        if(!online)return false;
        if(!here)return true;
        if(homePlays||personal)return false;
        return !(byHand&&(playsHere||fresh(now)));
    }
}
