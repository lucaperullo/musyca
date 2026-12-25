package io.github.lucaperullo.musyca;

import android.app.*;
import android.text.*;
import android.view.*;
import android.widget.*;
import java.util.*;

/** Adds to the queue here or at home: whole playlists, what Discover found, favourites, own songs, or any song
 * on YouTube Music. It stays open, so that several can be added. */
final class AddSongs {
    private final Main a;private final boolean shared;private final Runnable after;
    private final LinearLayout page;private final Dialog sheet;
    private final Set<String> added=new HashSet<>();
    private Set<String> shown=new HashSet<>();
    private int job;

    AddSongs(Main main,boolean shared,Runnable after){
        a=main;this.shared=shared;this.after=after;
        sheet=new Dialog(a);sheet.requestWindowFeature(Window.FEATURE_NO_TITLE);
        LinearLayout layout=a.box(false);a.pad(layout,19,14);
        LinearLayout header=a.add(layout,a.box(true),-1,52);
        a.add(header,a.text(shared?"Add to "+a.player.homeName():"Add to queue",22,UI.WHITE,720),0,-1);
        a.add(header,a.tap(a.label("Done",16,UI.PINK),sheet::dismiss),60,-1);
        EditText field=a.add(layout,new EditText(a),-1,48);
        field.setBackground(UI.shape(UI.SOFT,a.dp(16),0x22ffffff));a.pad(field,14,0);
        field.setTextSize(15);field.setSingleLine();field.setHint("Any song on YouTube Music, or yours");
        ScrollView sc=a.add(layout,new ScrollView(a),-1,0);a.scrollRate(sc);sc.setVerticalScrollBarEnabled(false);
        page=a.box(false);page.setPadding(0,a.dp(6),0,a.dp(20));sc.addView(page);
        sheet.setContentView(layout);Window window=sheet.getWindow();
        window.setBackgroundDrawable(UI.shape(0xff1d1d20,a.dp(32),0));window.setGravity(Gravity.BOTTOM);
        window.setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE);
        sheet.setOnDismissListener(d->{job++;if(after!=null&&!a.isDestroyed())after.run();});
        sheet.show();window.setLayout(a.dp(a.sw),a.dp(a.sh-a.bottom-a.top-40));
        field.addTextChangedListener(new TextWatcher(){
            public void beforeTextChanged(CharSequence s,int x,int y,int z){}
            public void onTextChanged(CharSequence s,int x,int y,int z){}
            public void afterTextChanged(Editable e){sc.scrollTo(0,0);fill(e.toString().trim());}
        });
        fill("");
    }
    private boolean fits(Song s){return shared?a.player.room.homeCanPlay(s):s.online()||!s.remote.isEmpty()||a.db.file(s).exists();}
    private List<Song> usable(List<Song> songs){List<Song> out=new ArrayList<>();for(Song s:songs){Song live=a.db.live(s);if(fits(live))out.add(live);}return out;}

    private void fill(String term){
        int ticket=++job;page.removeAllViews();shown=new HashSet<>();
        if(term.isEmpty()){
            boolean first=true;
            List<Mix> lists=new ArrayList<>(a.db.mixes);for(Store.Mate mate:a.db.house)lists.addAll(mate.lists);
            for(Mix m:lists){
                List<Song> songs=usable(m.songs);if(songs.isEmpty())continue;
                if(first){heading("Playlists");first=false;}
                row(m.name,songs.size()==1?"Add 1 song":"Add "+songs.size()+" songs",songs.get(0),m.id,songs);
            }
            List<Song> picks=new ArrayList<>(a.suggestions);picks.removeIf(a.db::unwelcome);
            shelf("Discover",picks,15);shelf("Recently played",a.db.recent,15);
            shelf("Favourites",a.db.hearts,200);shelf("Your songs",a.db.files,200);
            return;
        }
        List<Song> own=new ArrayList<>(a.db.files);own.addAll(a.db.hearts);for(Mix m:a.db.mixes)own.addAll(m.songs);own.addAll(a.db.recent);
        own.removeIf(s->!Mixes.matches(s,term));
        shelf("Yours",own,40);
        if(term.length()<2)return;
        TextView note=a.add(page,a.text("Searching YouTube Music…",14,UI.GREY,430),-1,44);
        a.handler.postDelayed(()->{if(ticket!=job)return;Store.io.execute(()->{
            List<Song> found=null;try{found=Catalog.request(term,null);}catch(Exception away){android.util.Log.w("Add","Search unavailable");}
            List<Song> songs=found;
            a.runOnUiThread(()->{
                if(ticket!=job||a.isDestroyed())return;
                if(songs==null||songs.isEmpty()){note.setText(songs==null?"Can’t reach YouTube Music. Check your connection.":"Nothing found on YouTube Music.");return;}
                page.removeView(note);shelf("YouTube Music",songs,40);
            });
        });},240);
    }
    private void heading(String name){a.add(page,a.text(name,17,UI.WHITE,700),-1,40,0,8,0,0);}
    private void shelf(String name,List<Song> songs,int most){
        boolean first=true;
        for(Song s:usable(songs)){
            if(most<=0)return;
            if(!shown.add(s.key))continue;
            if(first){heading(name);first=false;}
            most--;row(s.title,s.artist,s,s.key,List.of(s));
        }
    }
    private void row(String title,String detail,Song cover,String id,List<Song> songs){
        ImageView[] mark=new ImageView[1];
        LinearLayout row=a.add(page,a.tap(a.box(true),()->{
            List<Song> some=songs.subList(0,Math.min(100,songs.size()));
            if(shared)a.speakers.add(some,false);else for(Song s:some)a.player.add(s);
            added.add(id);mark(mark[0],id);
        }),-1,62);
        row.setContentDescription("Add "+title+", "+detail);
        a.add(row,a.cover(cover,10),46,46);a.gap(row,12);
        LinearLayout words=a.add(row,a.box(false),0,-2);
        a.add(words,a.text(title,16,UI.WHITE,580),-1,22);a.add(words,a.text(detail,13,UI.GREY,440),-1,20);
        mark[0]=a.add(row,a.icon(R.drawable.ic_add_circle,UI.PINK,10),44,44);mark(mark[0],id);
    }
    private void mark(ImageView v,String id){
        boolean on=added.contains(id);
        v.setImageResource(on?R.drawable.ic_check:R.drawable.ic_add_circle);v.setColorFilter(on?0xff67e8cb:UI.PINK);
    }
}
