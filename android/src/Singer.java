package io.github.lucaperullo.musyca;

import android.content.Context;
import android.content.res.AssetFileDescriptor;
import org.json.JSONObject;

/** How loud the singer is, in whatever plays: here the engine takes the voice out, at home the home does. */
final class Singer {
    static boolean on;
    static float level;
    private static boolean possible,begun,ready,home,staged,wasOn;
    private static float wasLevel;
    /** On its way to the home; of many values while the slider is drawn only the last follows. */
    private static Float wanted;

    static void begin(Context c){
        if(begun)return;begun=true;
        try(AssetFileDescriptor f=c.getAssets().openFd("sing.bin")){
            Engine.singerModel(c.getApplicationInfo().sourceDir,f.getStartOffset(),f.getLength());possible=true;
        }catch(java.io.IOException e){android.util.Log.w("Singer","The voice can't be told apart",e);}
    }
    static float heard(){return on?level:1;}
    private static void push(){Engine.singer(home?1:heard(),!home&&ready);}

    /** Whether this song's singer can be turned down where it sounds */
    static boolean can(Main a){
        Playback p=a.player;
        if(p==null||p.song==null||p.song.podcast||p.tv!=null)return false;
        if(p.remote)return a.speakers.status!=null&&a.speakers.status.has("voice");
        return possible&&(p.local==null||p.local.singer());
    }
    /** Whether the voice is still being looked for */
    static boolean looking(){return on&&!home&&Engine.singerState()==1;}

    static void set(Main a,boolean on,float level){
        Singer.on=on;Singer.level=Math.max(0,Math.min(1,level));push();
        if(home)send(a);
    }
    private static void send(Main a){
        boolean first=wanted==null;wanted=heard();
        if(first)next(a);
    }
    private static void next(Main a){
        Float value=wanted;
        a.player.room.request(Store.obj("action","setVoice","voice",(double)value),()->{});
        a.handler.postDelayed(()->{
            if(a.player==null||value.equals(wanted))wanted=null;else next(a);
        },160);
    }
    /** What the home says, and where the music sounds now. The listener's choice goes along with the music. */
    static void sync(Main a){
        if(a.player==null)return;
        JSONObject state=a.speakers.status;
        boolean there=a.player.remote&&state!=null&&state.has("voice");
        if(there){
            float v=(float)state.optDouble("voice",1);
            if(!home){home=true;push();if(on&&v>=.995f){send(a);return;}}
            if(wanted==null&&Math.abs(v-heard())>.005f){on=v<.995f;if(on)level=v;}
        }else if(home&&!a.player.remote){home=false;wanted=null;push();}
    }
    /** Lyrics are on the screen: looking for the voice now makes it go at once when it is turned down. */
    static void lyrics(boolean shown){if(ready!=shown){ready=shown;push();}}
    /** The karaoke stage opens with the singer as quiet as can be, and gives everything back when it closes. */
    static void stage(Main a,boolean open){
        if(open==staged)return;
        staged=open;
        if(open){wasOn=on;wasLevel=level;set(a,true,0);}
        else set(a,wasOn,wasLevel);
    }
}
