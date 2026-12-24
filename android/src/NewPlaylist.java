package io.github.lucaperullo.musyca;

import android.app.Dialog;
import android.text.*;
import android.view.*;
import android.widget.*;
import java.util.*;

/** The sheet for a new playlist. It suggests songs from the first second. */
final class NewPlaylist {
    private final Main a;
    private final Store db;
    private final List<Song> chosen=new ArrayList<>();
    private List<Song> suggested=new ArrayList<>();
    private final Mixes.Book<Song> book;
    /** Stations already asked for, by song */
    private final Map<String,List<Song>> stations=new HashMap<>();
    private final Dialog sheet;
    private final EditText name;
    private final ScrollView sc;
    private final LinearLayout page;
    private boolean looking,unreachable;
    private int ticket,drawn;

    NewPlaylist(Main app,List<Song> initial){
        a=app;db=a.db;book=Maker.book(db);
        for(Song s:initial)if(!chosen.contains(s))chosen.add(s);
        sheet=new Dialog(a);sheet.requestWindowFeature(Window.FEATURE_NO_TITLE);
        LinearLayout layout=a.box(false);a.pad(layout,19,14);
        LinearLayout header=a.add(layout,a.box(true),-1,52);
        a.add(header,a.tap(a.label("Cancel",16,UI.PINK),sheet::dismiss),62,-1);
        a.add(header,a.label("New playlist",17,UI.WHITE),0,-1);
        a.add(header,a.tap(a.label("Create",16,UI.PINK),this::create),62,-1);
        name=a.add(layout,new EditText(a),-1,48,0,4,0,8);
        name.setBackground(UI.shape(UI.SOFT,a.dp(16),0x22ffffff));a.pad(name,14,0);
        name.setTextSize(17);name.setTextColor(UI.WHITE);name.setHintTextColor(UI.GREY);name.setSingleLine();
        name.setFilters(new InputFilter[]{new InputFilter.LengthFilter(80)});name.setContentDescription("Playlist name");
        sc=a.add(layout,new ScrollView(a),-1,0);a.scrollRate(sc);sc.setVerticalScrollBarEnabled(false);
        page=a.box(false);sc.addView(page);
        sheet.setContentView(layout);Window window=sheet.getWindow();
        window.setBackgroundDrawable(UI.shape(0xff1d1d20,a.dp(32),0));window.setGravity(Gravity.BOTTOM);
        window.setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE);
        sheet.setOnDismissListener(d->ticket++);sheet.show();
        window.setLayout(a.dp(a.sw),a.dp(a.sh-a.bottom-a.top-40));
        name.addTextChangedListener(new TextWatcher(){
            String before="";
            public void beforeTextChanged(CharSequence s,int x,int y,int z){}
            public void onTextChanged(CharSequence s,int x,int y,int z){}
            public void afterTextChanged(Editable e){
                String now=e.toString().trim();if(now.equals(before))return;
                before=now;if(chosen.isEmpty())suggest();
            }
        });
        suggest();
    }
    private String typed(){return name.getText().toString().trim();}
    private String proposal(){return Mixes.proposal(chosen,java.time.LocalTime.now().getHour());}
    private void create(){
        Mix list=new Mix(typed().isEmpty()?proposal():typed());list.songs.addAll(chosen);
        a.save(list);sheet.dismiss();a.toast("Playlist saved");a.render(false);
    }
    private Set<String> ruledOut(){
        Set<String> out=new HashSet<>(db.hidden);for(Song s:chosen)out.add(s.key);return out;
    }

    /** What fits now: the stations of the last songs chosen, else what the name says, else what is liked most */
    private void suggest(){
        int now=++ticket;looking=unreachable=false;
        if(!chosen.isEmpty()){
            List<Song> seeds=new ArrayList<>(chosen.subList(Math.max(0,chosen.size()-3),chosen.size()));
            seeds.removeIf(s->s.podcast);
            List<Song> missing=new ArrayList<>(seeds);missing.removeIf(s->stations.containsKey(s.key));
            if(missing.isEmpty()){rank(seeds);return;}
            looking=true;draw();
            a.handler.postDelayed(()->{if(now!=ticket)return;Store.io.execute(()->{
                List<List<Song>> found=Maker.stations(missing);
                a.runOnUiThread(()->{
                    for(int i=0;i<missing.size();i++)if(found.get(i)!=null)stations.put(missing.get(i).key,found.get(i));
                    if(now!=ticket)return;
                    looking=false;rank(seeds);
                });
            });},300);
            return;
        }
        String words=typed();
        if(words.length()<3){suggested=Mixes.pick(book.top(40),ruledOut(),12);draw();return;}
        List<Song> own=new ArrayList<>();for(Song s:book.songs.values())if(Mixes.matches(s,words))own.add(s);
        suggested=Mixes.pick(own,ruledOut(),12);looking=true;draw();
        a.handler.postDelayed(()->{if(now!=ticket)return;Store.io.execute(()->{
            List<Song> found=null;
            try{found=Catalog.request(words,null);}catch(Exception ignored){}
            List<Song> songs=found;
            a.runOnUiThread(()->{
                if(now!=ticket)return;
                looking=false;unreachable=songs==null;
                List<Song> all=new ArrayList<>(own);if(songs!=null)all.addAll(songs);
                suggested=Mixes.pick(all,ruledOut(),12);draw();
            });
        });},500);
    }
    private void rank(List<Song> seeds){
        List<Song> from=new ArrayList<>();List<List<Song>> found=new ArrayList<>();
        for(Song s:seeds)if(stations.containsKey(s.key)){from.add(s);found.add(stations.get(s.key));}
        unreachable=from.isEmpty()&&!seeds.isEmpty();
        List<Song> known=new ArrayList<>(book.songs.values());
        suggested=Mixes.pick(new DiscoveryTaste(db).ordered(from,found,known,db.hidden),ruledOut(),12);
        draw();
    }

    private void add(List<Song> songs){
        for(Song s:songs)if(!chosen.contains(s))chosen.add(s);
        suggested.removeAll(chosen);
        suggest();
    }
    private void row(Song s,int icon,String what,Runnable tap,Runnable action){
        LinearLayout row=a.add(page,tap==null?a.box(true):a.tap(a.box(true),tap),-1,56);
        a.add(row,a.cover(s,9),44,44);a.gap(row,11);
        LinearLayout words=a.add(row,a.box(false),0,-2);
        a.add(words,a.text(s.title,15.5f,UI.WHITE,560),-1,21);a.add(words,a.text(s.artist,13,UI.GREY,430),-1,19);
        a.add(row,a.button(what+" "+s.title,icon,icon==R.drawable.ic_x?UI.GREY:UI.PINK,12,action),44,44);
    }
    private void draw(){
        int y=sc.getScrollY(),grown=chosen.size()-drawn;drawn=chosen.size();
        name.setHint(proposal());
        page.removeAllViews();
        if(!chosen.isEmpty()){
            a.add(page,a.text(chosen.size()==1?"1 song":chosen.size()+" songs",17,UI.WHITE,700),-1,38);
            for(Song s:chosen)row(s,R.drawable.ic_x,"Remove",null,()->{chosen.remove(s);suggest();});
            a.gap(page,8);
        }
        LinearLayout heading=a.add(page,a.box(true),-1,44);
        a.add(heading,a.text("Suggestions",17,UI.WHITE,700),0,-1);
        if(!suggested.isEmpty()){
            TextView ten=a.add(heading,a.tap(a.label("Add 10 that fit",13.5f,UI.PINK),()->add(new ArrayList<>(suggested.subList(0,Math.min(10,suggested.size()))))),-2,32);
            a.pad(ten,14,0);ten.setBackground(UI.shape(UI.SOFT,a.dp(17),0));
        }
        for(Song s:suggested)row(s,R.drawable.ic_plus,"Add",()->add(List.of(s)),()->add(List.of(s)));
        String note=looking?"Finding songs…":unreachable?"Can’t reach the music catalogue.":!suggested.isEmpty()?"":
            chosen.isEmpty()&&typed().length()<3?"Type a name or a mood, like Rainy Sunday.":"No songs found.";
        if(!note.isEmpty()){
            TextView t=a.add(page,a.text(note,15,UI.GREY,430),-1,-2,0,14,0,14);t.setSingleLine(false);
        }
        // Keep what was being read in place while the chosen songs above it grow or shrink.
        sc.post(()->sc.scrollTo(0,y>0?Math.max(0,y+grown*a.dp(56)):0));
    }
}
