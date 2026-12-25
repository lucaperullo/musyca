package io.github.lucaperullo.musyca;

import android.animation.ValueAnimator;
import android.content.Intent;
import android.graphics.*;
import android.graphics.drawable.*;
import android.net.Uri;
import android.text.InputType;
import android.view.*;
import android.widget.*;
import java.util.*;
import java.util.function.*;

/** Settings: a sheet with the sections along the top. */
final class SettingsPanel extends FrameLayout {
    static final String[] NAMES={"Look","Sound and lyrics","TV","Home","Library","About"};
    static final int[] ICONS={R.drawable.ic_palette,R.drawable.ic_speaker,R.drawable.ic_tv,R.drawable.ic_laptop,R.drawable.ic_library_stack,R.drawable.ic_info};
    static final int[] TINTS={0xffff2e6b,0xffff9500,0xff5e5ce6,0xff249f9d,0xff3687ee,0xffb04be0};
    static final String[] SIZES={"Small","Medium","Large"};
    static int shown;
    final Main a;
    final Speakers room;
    final LinearLayout body,header;
    final ScrollView sc;
    final HorizontalScrollView bar;
    final FrameLayout surface,chips;
    final LinearLayout names;
    final View here;
    final int margin;
    /** Brings the open section up to date */
    Runnable live;
    /** Homes that can be joined, on top of the Home section */
    LinearLayout near;
    String drawnNear="";
    EditText codeField;
    float origin;

    static float lyricSize(Store db){return switch(db.prefs.getString("lyricSize","Medium")){case "Small" -> 22;case "Large" -> 36;default -> 28;};}

    SettingsPanel(Main app){
        super(app);a=app;room=a.speakers;margin=Math.max(a.top,Math.round(a.sh*.07f));
        setBackgroundColor(0x85000000);setOnClickListener(v->close());
        surface=a.at(this,new FrameLayout(a),0,margin,-1,-1);
        FrameLayout.LayoutParams lp=(FrameLayout.LayoutParams)surface.getLayoutParams();lp.height=a.dp(a.sh-margin);
        Design.continuous(surface,a.dp(34),true);
        surface.setBackground(new Wash(a));surface.setClickable(true);
        View grab=a.at(surface,new View(a),a.sw/2-19,7,38,5);
        grab.setBackground(UI.shape(0x66ffffff,a.dp(4),0));
        LinearLayout column=a.at(surface,a.box(false),0,0,-1,-1);
        header=a.add(column,a.box(true),-1,48,20,25,20,14);
        TextView title=a.add(header,a.text("Settings",32,UI.WHITE,740),0,-1);title.setAccessibilityHeading(true);
        a.add(header,a.circle("Done",R.drawable.ic_x,false,this::close),44,44);

        bar=a.add(column,new HorizontalScrollView(a),-1,44);bar.setHorizontalScrollBarEnabled(false);bar.setClipToPadding(false);bar.setPadding(a.dp(20),0,a.dp(20),0);
        chips=new FrameLayout(a);bar.addView(chips);
        names=new LinearLayout(a);
        for(int i=0;i<NAMES.length;i++){
            int id=i;
            LinearLayout chip=a.add(names,a.tap(a.box(true),()->choose(id)),-2,42,0,0,i+1<NAMES.length?8:0,0);
            chip.setBackground(UI.shape(0x12ffffff,a.dp(21),0));chip.setPadding(a.dp(7),0,a.dp(14),0);
            badge(chip,ICONS[i],TINTS[i],27);a.gap(chip,8);
            a.add(chip,a.text(NAMES[i],14,UI.WHITE,620),-2,-1);
            chip.setContentDescription(NAMES[i]);
        }
        chips.addView(names);
        here=new View(a);here.setBackground(UI.shape(0x1fffffff,a.dp(21),0x1cffffff));here.setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_NO);
        chips.addView(here,0,new FrameLayout.LayoutParams(1,a.dp(42)));

        sc=a.add(column,new ScrollView(a),-1,0);a.scrollRate(sc);sc.setVerticalScrollBarEnabled(false);
        // What is scrolled away doesn't show behind the title.
        sc.addOnLayoutChangeListener((v,l,t,r,b,ol,ot,or,ob)->v.setClipBounds(new Rect(0,0,r-l,b-t)));
        body=a.box(false);body.setPadding(a.dp(20),a.dp(20),a.dp(20),a.dp(a.bottom+40));sc.addView(body);
        fill();
        names.addOnLayoutChangeListener((v,l,t,r,b,ol,ot,or,ob)->{if(r!=or)mark(false);});
        surface.setTranslationY(a.dp(a.sh));surface.animate().translationY(0).setDuration(395).setInterpolator(TabLens.spring(18,1,.395)).start();
    }

    // The sections
    void choose(int id){
        if(id==shown)return;
        shown=id;mark(true);fill();
        body.setAlpha(0);body.setTranslationY(a.dp(9));body.animate().alpha(1).translationY(0).setDuration(240).setInterpolator(Design.EASE).start();
        hideKeyboard();sc.scrollTo(0,0);
    }
    /** Slides the light behind the open section's name */
    void mark(boolean slide){
        View chip=names.getChildAt(shown);
        for(int i=0;i<names.getChildCount();i++)names.getChildAt(i).setSelected(i==shown);
        slide(here,chip.getLeft(),chip.getWidth(),slide);
        int to=chip.getLeft()+chip.getWidth()/2-(a.dp(a.sw)-a.dp(40))/2;
        if(slide)bar.smoothScrollTo(to,0);else bar.scrollTo(to,0);
    }
    static void slide(View mark,int x,int width,boolean moving){
        int from=Math.round(mark.getTranslationX()),was=mark.getWidth();
        if(mark.getTag() instanceof ValueAnimator old)old.cancel();
        if(!moving||!ValueAnimator.areAnimatorsEnabled()){place(mark,x,width);return;}
        ValueAnimator go=ValueAnimator.ofFloat(0,1).setDuration(380);go.setInterpolator(TabLens.spring(20,.82,.38));
        go.addUpdateListener(v->{float f=(float)v.getAnimatedValue();place(mark,Math.round(from+(x-from)*f),Math.round(was+(width-was)*f));});
        mark.setTag(go);go.start();
    }
    static void place(View mark,int x,int width){
        mark.setTranslationX(x);ViewGroup.LayoutParams lp=mark.getLayoutParams();
        if(lp.width!=width){lp.width=Math.max(1,width);mark.setLayoutParams(lp);}
    }
    void fill(){
        live=null;near=null;codeField=null;a.player.trip.onChange=null;body.removeAllViews();
        switch(shown){case 0 -> look();case 1 -> sound();case 2 -> television();case 3 -> home();case 4 -> library();default -> about();}
        update();
    }
    void update(){if(live!=null)live.run();}

    void look(){
        heading("Colours",true);
        Song song=a.player.song!=null?a.player.song:!a.db.recent.isEmpty()?a.db.recent.get(0):a.db.files.isEmpty()?null:a.db.files.get(0);
        boolean on=a.db.prefs.getBoolean("coverColours",true);
        LinearLayout row=a.add(body,a.box(true),-1,-2);
        picture(row,"From the cover",song,true,on);a.gap(row,14);picture(row,"Plain",song,false,!on);
        note(on?"Pages and the player take on the colours of the song’s picture.":"Pages and the player stay grey, whatever plays.");
        LinearLayout launch=panel(16);
        line(launch,"Launch animation","The groove that opens "+Edition.NAME,pill("Watch it",R.drawable.ic_play_fill,this::replay));
    }
    /** A song's picture on the colours it gives, or on grey */
    void picture(LinearLayout row,String name,Song song,boolean colourful,boolean on){
        LinearLayout card=a.add(row,a.tap(a.box(false),()->{
            if(a.db.prefs.getBoolean("coverColours",true)==colourful)return;
            a.db.prefs.edit().putBoolean("coverColours",colourful).apply();a.render(false);fill();
        }),0,-2);
        card.setBackground(UI.shape(on?0x1affffff:0x0dffffff,a.dp(20),0));
        ((GradientDrawable)card.getBackground()).setStroke(a.dp(on?1.7f:.7f),on?UI.PINK:0x1affffff);
        card.setPadding(a.dp(11),a.dp(11),a.dp(11),a.dp(12));card.setSelected(on);card.setContentDescription(name);
        FrameLayout swatch=a.add(card,new FrameLayout(a),-1,84);Design.continuous(swatch,a.dp(12),false);
        Bitmap art=song==null?null:Art.images.get(song.key);
        swatch.setBackground(Design.wash(a,colourful?Design.palette(art,song):Design.PLAIN,true));
        View middle=song==null?a.icon(R.drawable.ic_music_2,UI.WHITE,14):a.cover(song,9);
        swatch.addView(middle,new FrameLayout.LayoutParams(a.dp(54),a.dp(54),Gravity.CENTER));
        a.add(card,a.label(name,13,on?UI.WHITE:0xb8ffffff),-1,-2,0,10,0,0);
    }
    void replay(){close();postDelayed(()->Opening.replay(a),320);}

    void sound(){
        heading("Sound",true);
        toggle(panel(0),"Launch sound","A soft chime when "+Edition.NAME+" opens","launchSound",null);
        heading("Lyrics",false);
        FrameLayout sample=a.add(body,new FrameLayout(a),-1,88,0,0,0,12);sample.setBackground(UI.shape(0x38000000,a.dp(20),0));
        android.text.SpannableString line=new android.text.SpannableString("Leave the porch light on");
        line.setSpan(new android.text.style.ForegroundColorSpan(0x6bffffff),16,line.length(),0);
        TextView words=a.at(sample,a.label("",lyricSize(a.db),UI.WHITE),10,0,-1,-1);words.setText(line);words.setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_NO);
        ((FrameLayout.LayoutParams)words.getLayoutParams()).rightMargin=a.dp(10);
        words.setTypeface(Typeface.create(Typeface.DEFAULT,740,false));words.setLetterSpacing(-.026f);words.setEllipsize(null);
        Runnable fit=()->{
            // As large as chosen, if the line still fits
            words.setTextSize(lyricSize(a.db));float room=a.dp(a.sw-64),wide=words.getPaint().measureText(line.toString());
            if(wide>room)words.setTextSize(lyricSize(a.db)*room/wide);
        };fit.run();
        int size=java.util.Arrays.asList(SIZES).indexOf(a.db.prefs.getString("lyricSize","Medium"));
        choices(SIZES,size,i->{
            a.db.prefs.edit().putString("lyricSize",SIZES[i]).apply();
            fit.run();
            if(a.panel!=null&&a.expanded)a.panel.refresh();
        });
        toggle(panel(14),"Look for lyrics online",Edition.LYRICS,"lyricsOnline",null);
        heading("Search",false);
        LinearLayout search=panel(0);
        line(search,"Podcasts","Search also finds shows and episodes",flip("Podcasts",a.podcasts(),on->{a.db.prefs.edit().putBoolean("podcasts",on).apply();a.show=null;a.talking=false;if(a.tab==3)a.showTab(3);}));
        heading("Discover",false);
        LinearLayout discover=panel(0);
        toggle(discover,"Keep the music coming","Adds new songs as you get to the end of the mix","continuousDiscovery",()->a.render(false));
        rule(discover);disliked(discover);
    }
    private boolean showDisliked;
    /** What was disliked, and the way back */
    private void disliked(LinearLayout card){
        LinearLayout part=a.add(card,a.box(false),-1,-2);Runnable[] draw=new Runnable[1];
        draw[0]=()->{
            part.removeAllViews();Dislikes all=a.db.dislikes;
            int songs=all.songs.size(),artists=all.artists.size();
            String said=(songs==0?"":songs==1?"1 song":songs+" songs")+(songs>0&&artists>0?" and ":"")+(artists==0?"":artists==1?"1 artist":artists+" artists");
            line(part,"Disliked",said.isEmpty()?"Nothing yet. Use the thumb beside a song.":said,
                all.empty()?new Space(a):pill(showDisliked?"Hide":"Show",0,()->{showDisliked=!showDisliked;draw[0].run();}));
            if(!showDisliked)return;
            List<String> names=new ArrayList<>(all.artists.values());names.sort(String.CASE_INSENSITIVE_ORDER);
            for(String name:names){rule(part);line(part,name,"Artist",pill("Allow",0,()->{a.db.dislikes(a.db.dislikes.on(name));draw[0].run();if(a.expanded)a.dirtyUI=true;else a.render(false);}));}
            for(Dislikes.Entry e:all.songs.subList(0,Math.min(60,songs))){
                rule(part);line(part,e.title,e.artist,pill("Allow",0,()->{a.db.dislikes(a.db.dislikes.without(e.key));draw[0].run();if(a.expanded)a.dirtyUI=true;else a.render(false);}));
            }
        };
        draw[0].run();
    }

    void television(){
        Playback p=a.player;
        heading("Play on a TV",true);
        LinearLayout list=panel(0);
        String[] drawn={null};
        live=()->{
            List<TV> all=new ArrayList<>(p.tvs);
            for(TV tv:p.linkedTVs())if(!all.contains(tv))all.add(tv);
            if(p.tv!=null&&!all.contains(p.tv))all.add(p.tv);
            StringBuilder state=new StringBuilder().append(p.looking).append(p.tv==null?"":p.tv.id).append(p.reaching==null?"":p.reaching.id);
            for(TV tv:all)state.append(tv.id).append(tv.name);
            if(state.toString().equals(drawn[0]))return;
            drawn[0]=state.toString();list.removeAllViews();
            for(TV tv:all){
                boolean here=tv.equals(p.tv),wait=tv.equals(p.reaching);
                LinearLayout row=a.add(list,a.box(true),-1,-2);row.setMinimumHeight(a.dp(62));
                LinearLayout reach=a.add(row,a.tap(a.box(true),()->{if(!here)p.connectTV(tv);}),0,62);
                badge(reach,R.drawable.ic_tv,0xff5e5ce6,36);a.gap(reach,12);
                LinearLayout names=a.add(reach,a.box(false),0,-2);
                a.add(names,a.text(tv.name,15,UI.WHITE,560),-1,-2);
                a.add(names,a.text(here?"Playing here":wait?"Connecting…":tv.way(),12.5f,here?0xff64e7c5:0xb0ffffff,430),-1,-2,0,3,0,0);
                if(here)a.add(row,pill("Disconnect",0,p::leaveTV),-2,34);
                else if(tv.linked()&&!wait)a.add(row,a.button("Remove "+tv.name,R.drawable.ic_trash_2,0xb0ffffff,11,()->p.forgetTV(tv)),42,42);
                rule(list);
            }
            line(list,p.looking?"Looking for TVs…":p.tvs.isEmpty()?"No TV found in this Wi-Fi":"TVs in this Wi-Fi","",p.looking?new Space(a):pill("Look again",R.drawable.ic_rotate_cw,p::findTVs));
        };
        heading("Link with TV code",false);
        code(body,"Code on the TV","Link",android.text.InputType.TYPE_CLASS_NUMBER,text->p.linkTV(text,fault->{if(fault==null)hideKeyboard();else p.problem("Couldn’t link the TV",fault);}));
        note("On the TV, open YouTube, then Settings, then Link with TV code. This works with any smart TV, console or TV stick.");
        note("The video plays in the TV’s own YouTube app, with whatever ads YouTube shows there. Songs from your own files stay here.");
        p.findTVs();
    }

    void nearby(){
        if(near==null)return;
        List<Nearby.Home> homes=a.player.near();
        String state=Main.names(homes)+(a.player.joining==null?"":a.player.joining.id);
        if(state.equals(drawnNear))return;
        drawnNear=state;near.removeAllViews();codeField=null;
        for(Nearby.Home home:homes){
            LinearLayout card=a.add(near,a.box(false),-1,-2,0,0,0,14);frame(card);
            boolean joining=a.player.joining!=null&&a.player.joining.id.equals(home.id);
            line(card,home.name,home.open?"In this Wi-Fi":"In this Wi-Fi. It asks for its setup code.",
                home.open?pill(joining?"Joining…":"Join",0,()->a.join(home)):new Space(a));
            if(!home.open){
                EditText field=code(card,"Setup code",text->connect("",text));if(codeField==null)codeField=field;
                a.gap(card,14);
            }
        }
    }
    void askCode(){
        EditText field=codeField;if(field==null)return;
        field.postDelayed(()->{
            field.requestFocus();sc.smoothScrollTo(0,0);
            a.getSystemService(android.view.inputmethod.InputMethodManager.class).showSoftInput(field,0);
        },420);
    }

    void home(){
        near=a.add(body,a.box(false),-1,-2);drawnNear="";nearby();
        if(!Edition.KNOWS_HOME&&!a.db.paired()){invitation();return;}
        heading("At home",true);
        LinearLayout card=panel(0);card.setPadding(a.dp(15),a.dp(15),a.dp(15),a.dp(11));
        LinearLayout top=a.add(card,a.box(true),-1,58);
        FrameLayout artwork=a.add(top,new FrameLayout(a),58,58);a.gap(top,13);
        LinearLayout name=a.add(top,a.box(false),0,-2);
        TextView connected=a.add(name,a.text("",13,0xff64e7c5,620),-1,18),track=a.add(name,a.text("",17,UI.WHITE,640),-1,23),artist=a.add(name,a.text("",13,0xb0ffffff,430),-1,18);
        a.gap(top,6);
        ImageView play=a.add(top,a.circle("Play or pause at home",R.drawable.ic_play_fill,false,room::pause),44,44);
        LinearLayout row=a.add(card,a.box(true),-1,39,0,10,0,0);
        a.add(row,a.icon(R.drawable.ic_speaker,0xbfffffff,1),20,20);a.gap(row,10);
        GlassSlider slider=a.add(row,new GlassSlider(a,true),0,39);slider.setMax(100);slider.immersive=true;slider.setContentDescription("Home volume");
        TextView volume=a.add(row,a.label("",12,UI.WHITE),40,-1,8,0,0,0);
        boolean[] adjusting={false};
        slider.setOnSeekBarChangeListener(new SeekBar.OnSeekBarChangeListener(){
            public void onStartTrackingTouch(SeekBar s){adjusting[0]=true;}
            public void onProgressChanged(SeekBar s,int v,boolean user){volume.setText(v+"%");}
            public void onStopTrackingTouch(SeekBar s){adjusting[0]=false;room.send(Store.obj("action","setGain","gain",s.getProgress()/100.));}
        });

        heading("Play on",false);
        int[] routes={0,2,1};
        IntConsumer pick=choices(new String[]{"Automatic","Home","This phone"},a.player.route==0?0:a.player.route==2?1:2,i->{a.player.room.select(routes[i]);a.render(false);update();});
        note("Automatic plays at home while the server is near, and here when it isn’t. After half an hour of silence here, new music goes home again.");

        LinearLayout together=a.add(body,a.box(false),-1,-2);
        TextView head=a.add(together,a.text("Listen together",17,UI.WHITE,640),-1,-2,2,24,0,10);head.setAccessibilityHeading(true);
        LinearLayout join=a.add(together,a.box(false),-1,-2);frame(join);
        Switch[] joined={null};
        TextView joinNote=line(join,"Play here too","Only the server’s music plays here",joined[0]=flip("Play here too",a.player.listen.joined,on->{
            if(on==a.player.listen.joined)return;
            if(on&&!a.player.remote){a.toast("Choose Home and play a song first");joined[0].setChecked(false);return;}
            a.player.listen.join(on);update();
        }));
        GlassSlider level=a.add(join,new GlassSlider(a,true),-1,38,0,0,0,10);level.immersive=true;level.setMax(100);
        level.setProgress(Math.round(a.player.listen.level*100));level.setContentDescription("Music volume on this phone");
        level.setOnSeekBarChangeListener(new SeekBar.OnSeekBarChangeListener(){
            public void onStartTrackingTouch(SeekBar s){}
            public void onProgressChanged(SeekBar s,int v,boolean user){if(user)a.player.listen.setLevel(v/100f);}
            public void onStopTrackingTouch(SeekBar s){}
        });

        heading("Connection",false);
        LinearLayout server=panel(0);
        toggle(server,"Tell me when someone adds a song","","sharedNotices",null);rule(server);
        toggle(server,"Show my playlists to everyone here","They can play them, not change them","sharePlaylists",()->a.sync(false));rule(server);
        TextView address=line(server,a.db.prefs.getString("homeName",Edition.HOME),"Not in reach right now",pill("Reconnect",R.drawable.ic_rotate_cw,()->connect("","")));
        if(a.db.paired()){
            rule(server);
            line(server,"Forget this home","",pill("Forget",0,()->new android.app.AlertDialog.Builder(a)
                .setMessage("Forget "+a.db.prefs.getString("homeName",Edition.HOME)+"? Its songs leave your library. Songs saved here stay.")
                .setNegativeButton("Cancel",null).setPositiveButton("Forget",(d,k)->a.forgetHome()).show()));
        }
        LinearLayout change=a.add(body,a.box(true),-1,46,3,0,0,0);
        a.add(change,a.text("Change the connection",13.5f,0xb0ffffff,520),-2,-1);
        ImageView chevron=a.add(change,a.icon(R.drawable.ic_chevron_right,0xb0ffffff,5),26,26);
        LinearLayout fields=a.add(body,a.box(false),-1,-2);fields.setVisibility(GONE);
        a.tap(change,()->{
            boolean open=fields.getVisibility()!=VISIBLE;fields.setVisibility(open?VISIBLE:GONE);
            chevron.animate().rotation(open?90:0).setDuration(200).start();
            if(open)fields.post(()->sc.smoothScrollTo(0,body.getHeight()));
        });
        code(fields,"Setup code",text->connect("",text));
        words(fields,"Favourites and playlists are shared with that home.",12.5f,10);

        Song[] displayed={null};boolean[] first={true};
        live=()->{
            Song song=room.current();boolean online=a.db.online&&room.status!=null;
            if(first[0]||!Objects.equals(song,displayed[0])){
                artwork.removeAllViews();displayed[0]=song;first[0]=false;
                if(song==null){ImageView none=a.at(artwork,a.icon(R.drawable.ic_audio_lines,UI.WHITE,16),0,0,58,58);none.setBackground(UI.shape(0x1fffffff,a.dp(14),0));}
                else a.at(artwork,a.cover(song,13),0,0,58,58);
            }
            connected.setText("●  "+(online?a.db.prefs.getString("homeName",Edition.HOME):"Server offline"));
            connected.setTextColor(online?0xff64e7c5:0xffffb555);
            track.setText(song!=null?song.title:online?"Ready to play":"Connect at home");
            artist.setText(song!=null?song.artist:"Home audio");
            play.setVisibility(online&&song!=null?VISIBLE:GONE);
            play.setImageResource(room.playing()?R.drawable.ic_pause_fill:R.drawable.ic_play_fill);
            row.setVisibility(online?VISIBLE:GONE);
            if(online&&!adjusting[0]){int now=(int)Math.round(room.status.optDouble("gain")*100);slider.setProgress(now);volume.setText(now+"%");}
            pick.accept(a.player.route==0?0:a.player.route==2?1:2);
            address.setText(online?a.db.host:"Not in reach right now");
            together.setVisibility(a.player.listen.joined||online&&room.status.optBoolean("multiroom")?VISIBLE:GONE);
            joinNote.setText("Only the server’s music plays here"+(online&&room.status.has("listeners")?" · "+room.status.optInt("listeners")+" joined":""));
            if(joined[0].isChecked()!=a.player.listen.joined)joined[0].setChecked(a.player.listen.joined);
            level.setVisibility(a.player.listen.joined?VISIBLE:GONE);
        };
    }
    void invitation(){
        LinearLayout all=a.add(body,a.box(false),-1,-2);all.setGravity(Gravity.CENTER_HORIZONTAL);
        ImageView mark=a.add(all,a.icon(R.drawable.ic_laptop,UI.WHITE,20),74,74,0,14,0,16);mark.setBackground(a.gradient(0xff34b3b0,0xff249f9d,24));
        a.add(all,a.label("One queue for the whole house",20,UI.WHITE),-1,-2);
        TextView why=words(all,Edition.NAME+" works on its own. If you like, run "+Edition.NAME+" Home on a computer that stays on, and everyone at home can add songs and hear them on the same speakers.",14,8);
        why.setGravity(Gravity.CENTER);a.gap(all,20);
        code(all,"Setup code",text->connect("",text));
        words(all,Edition.NAME+" Home prints the code. Favourites and playlists are then shared with that home.",12.5f,10);
    }
    void connect(String host,String password){
        try{
            boolean had=a.db.paired();
            a.db.pair(host.isEmpty()?a.db.host:host,password);
            if(!a.db.paired()){a.toast(Edition.KNOWS_HOME?"Enter your phone account password":"Paste the setup code of a home server");return;}
            hideKeyboard();a.player.room.visible(a.visible);a.sync(true);
            if(!had||!password.isEmpty())fill();
        }catch(Exception e){a.toast(Edition.KNOWS_HOME?"Check the home address and password":"Check the home setup code");}
    }

    void library(){
        heading("On this phone",true);
        LinearLayout row=a.add(body,a.box(true),-1,-2);
        double seconds=0;for(Song s:a.db.files)seconds+=s.seconds;
        int minutes=(int)(seconds/60);
        count(row,a.db.files.size(),"songs");a.gap(row,10);count(row,a.db.hearts.size(),"favourites");a.gap(row,10);
        count(row,a.db.mixes.size(),"playlists");a.gap(row,10);count(row,minutes<600?minutes:minutes/60,minutes<600?"minutes":"hours");
        if((a.db.paired()||Edition.KNOWS_HOME)&&!a.db.localHostOnly()){
            heading("Offline",false);
            LinearLayout offline=panel(0);
            TextView save=pill("Save",0,a.player.trip::toggle);
            TextView progress=line(offline,"Prepare for a trip",a.player.trip.status,save);rule(offline);
            toggle(offline,"Tell me about offline saves",room.saved.size()+" songs saved at home","offlineNotices",null);
            live=()->{progress.setText(a.player.trip.status);save.setText(a.player.trip.running?"Stop":"Save");};
            a.player.trip.onChange=live;
        }
        int heard=a.db.recent.size();boolean kept=heard>0||!a.db.plays.isEmpty();
        TextView clear=pill("Clear",0,()->a.menu("Clear your listening history?",i->{
            if(i!=0)return;
            a.db.recent.clear();a.db.forgetPlays();a.db.save();a.render(false);fill();
        },"Remove "+heard+(heard==1?" song":" songs"),"Keep it"));
        clear.setEnabled(kept);clear.setAlpha(kept?1:.4f);
        line(panel(14),"Listening history",heard==0?"Nothing yet":heard+(heard==1?" song":" songs")+", kept only here",clear);
        note("Your history stays on this phone. Discover asks YouTube Music for songs like the ones you love.");
    }
    void count(LinearLayout row,int number,String label){
        LinearLayout card=a.add(row,a.box(false),0,-2);card.setGravity(Gravity.CENTER);card.setPadding(0,a.dp(14),0,a.dp(14));
        card.setBackground(UI.shape(0x0fffffff,a.dp(18),0x1affffff));
        a.add(card,a.label(String.valueOf(number),24,UI.WHITE),-1,-2);a.add(card,a.label(label,11.5f,0xb0ffffff),-1,-2,0,4,0,0);
        card.setContentDescription(number+" "+label);
    }

    void about(){
        LinearLayout all=a.add(body,a.box(false),-1,-2);all.setGravity(Gravity.CENTER_HORIZONTAL);
        View mark=a.add(all,a.tap(new Mark(a),this::replay),142,102,0,10,0,14);mark.setContentDescription("Watch the launch animation");
        a.add(all,a.label(Edition.NAME,21,UI.WHITE),-1,-2);
        String version="";
        try{var info=a.getPackageManager().getPackageInfo(a.getPackageName(),0);version="Version "+info.versionName+" ("+info.getLongVersionCode()+")";}catch(Exception ignored){}
        a.add(all,a.text(version,13,0xb0ffffff,430),-2,-2,0,7,0,16);
        LinearLayout links=a.add(all,a.box(true),-2,-2,0,0,0,6);
        for(String[] link:Edition.LINKS){
            if(links.getChildCount()>0)a.gap(links,8);
            a.add(links,pill(link[0],0,()->{try{a.startActivity(new Intent(Intent.ACTION_VIEW,Uri.parse(link[1])));}catch(Exception e){a.toast(link[1]);}}),-2,34);
        }
        for(String text:Edition.ABOUT)words(all,text,13,11).setGravity(Gravity.CENTER);
        if(Updates.here())updates();
    }
    /** What is new, and whether the app looks for it by itself */
    private void updates(){
        LinearLayout card=panel(20),state=a.add(card,a.box(false),-1,-2);
        Runnable draw=()->{
            state.removeAllViews();Updates.Found next=Updates.found;
            if(next!=null){
                int part=Updates.progress;
                TextView go=pill(part>=0?part+" %":"Update",part>=0?0:R.drawable.ic_download,()->Updates.fetch(a));go.setEnabled(part<0);
                line(state,Edition.NAME+" "+next.version+" is here",next.weight()+". Android asks you before it installs.",go);
                rule(state);line(state,"What’s new","On the page of this version",pill("Read",0,()->open(next.page)));
            }else line(state,Updates.looking?"Looking for a new version…":Updates.unreachable?"Couldn’t look for a new version":a.db.prefs.contains("updatesLooked")?"This is the newest version":"New versions",
                Updates.unreachable?"Check your connection and try again.":"",Updates.looking?new Space(a):pill("Look now",R.drawable.ic_rotate_cw,()->Updates.look(a,true)));
        };
        draw.run();Updates.changed=()->{if(state.isAttachedToWindow())draw.run();};
        rule(card);toggle(card,"Look by itself","Asks GitHub once a day","updates",null);
    }
    private void open(String page){try{a.startActivity(new Intent(Intent.ACTION_VIEW,Uri.parse(page)));}catch(Exception e){a.toast(page);}
    }

    // The pieces
    void heading(String text,boolean first){a.add(body,a.text(text,17,UI.WHITE,640),-1,-2,2,first?0:24,0,10).setAccessibilityHeading(true);}
    TextView words(LinearLayout parent,String text,float size,int above){
        TextView t=a.add(parent,a.text(text,size,0xb0ffffff,430),-1,-2,3,above,3,0);t.setSingleLine(false);t.setLineSpacing(a.dp(2),1);return t;
    }
    void note(String text){words(body,text,12.5f,10);}
    void frame(LinearLayout l){l.setBackground(UI.shape(0x0fffffff,a.dp(22),0x1affffff));a.pad(l,16,0);}
    LinearLayout panel(int above){LinearLayout l=a.add(body,a.box(false),-1,-2,0,above,0,0);frame(l);return l;}
    void rule(LinearLayout l){a.add(l,new View(a),-1,1).setBackgroundColor(0x1affffff);}
    /** Returns the smaller line, for later changes */
    TextView line(LinearLayout parent,String label,String detail,View side){
        LinearLayout l=a.add(parent,a.box(true),-1,-2);l.setMinimumHeight(a.dp(60));l.setPadding(0,a.dp(11),0,a.dp(11));
        LinearLayout text=a.add(l,a.box(false),0,-2);
        TextView name=a.add(text,a.text(label,15,UI.WHITE,540),-1,-2);name.setSingleLine(false);
        TextView small=a.add(text,a.text(detail,12.5f,0xb0ffffff,430),-1,-2,0,3,0,0);small.setSingleLine(false);
        if(detail.isEmpty())small.setVisibility(GONE);
        a.gap(l,14);
        if(side instanceof Switch sw){a.add(l,side,64,40);l.setOnClickListener(v->sw.toggle());}else a.add(l,side,-2,34);
        return small;
    }
    void toggle(LinearLayout l,String label,String detail,String key,Runnable then){
        line(l,label,detail,flip(label,a.db.prefs.getBoolean(key,true),on->{a.db.prefs.edit().putBoolean(key,on).apply();if(then!=null)then.run();}));
    }
    Switch flip(String label,boolean on,Consumer<Boolean> change){
        Switch sw=new Switch(a);sw.setChecked(on);sw.setContentDescription(label);
        sw.setThumbDrawable(UI.shape(Color.WHITE,a.dp(15),0));((GradientDrawable)sw.getThumbDrawable()).setSize(a.dp(33),a.dp(24));
        sw.setSwitchMinWidth(a.dp(61));sw.setShowText(false);
        GradientDrawable track=UI.shape(on?UI.PINK:0x44ffffff,a.dp(17),0);
        track.setSize(a.dp(61),a.dp(28));sw.setTrackDrawable(track);sw.setSplitTrack(false);
        sw.setOnCheckedChangeListener((button,checked)->{track.setColor(checked?UI.PINK:0x44ffffff);change.accept(checked);});
        return sw;
    }
    TextView pill(String label,int icon,Runnable run){
        TextView t=a.tap(a.label(label,13.5f,UI.WHITE),run);t.setPadding(a.dp(15),0,a.dp(15),0);t.setBackground(UI.shape(0x21ffffff,a.dp(17),0));
        if(icon!=0){Drawable d=a.getDrawable(icon).mutate();d.setTint(UI.WHITE);d.setBounds(0,0,a.dp(13),a.dp(13));t.setCompoundDrawables(d,null,null,null);t.setCompoundDrawablePadding(a.dp(6));}
        return t;
    }
    /** Equal choices, with a light that slides between them. Returns what moves it from outside */
    IntConsumer choices(String[] options,int selected,IntConsumer pick){
        FrameLayout all=a.add(body,new FrameLayout(a),-1,44);all.setBackground(UI.shape(0x12ffffff,a.dp(22),0x1affffff));a.pad(all,4,4);
        View light=new View(a);light.setBackground(UI.shape(0x30ffffff,a.dp(18),0));light.setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_NO);all.addView(light,new FrameLayout.LayoutParams(1,-1));
        LinearLayout row=new LinearLayout(a);all.addView(row,new FrameLayout.LayoutParams(-1,-1));
        int[] now={selected};
        IntConsumer move=i->{
            boolean moving=i!=now[0];now[0]=i;
            for(int k=0;k<row.getChildCount();k++)row.getChildAt(k).setSelected(k==i);
            View to=row.getChildAt(i);if(moving&&to.getWidth()>0)slide(light,to.getLeft(),to.getWidth(),true);
        };
        for(int i=0;i<options.length;i++){int id=i;a.add(row,a.tap(a.label(options[i],13.5f,UI.WHITE),()->{if(now[0]!=id){move.accept(id);pick.accept(id);}}),0,-1);}
        row.addOnLayoutChangeListener((v,l,t,r,b,ol,ot,or,ob)->{if(r-l!=or-ol){View to=row.getChildAt(now[0]);light.post(()->place(light,to.getLeft(),to.getWidth()));}});
        move.accept(selected);return move;
    }
    void field(LinearLayout parent,EditText f,String hint,int type){
        a.add(parent,f,-1,46);f.setSingleLine();f.setHint(hint);f.setTextSize(15);f.setInputType(type);f.setTextColor(UI.WHITE);f.setHintTextColor(0x80ffffff);
        f.setBackground(UI.shape(0x42000000,a.dp(23),0x1fffffff));a.pad(f,16,0);
    }
    EditText code(LinearLayout parent,String hint,Consumer<String> done){return code(parent,hint,"Connect",129,done);}
    EditText code(LinearLayout parent,String hint,String action,int type,Consumer<String> done){
        LinearLayout row=a.add(parent,a.box(true),-1,48);row.setBackground(UI.shape(0x42000000,a.dp(24),0x1fffffff));a.pad(row,5,5);
        EditText f=a.add(row,new EditText(a),0,-1);f.setSingleLine();f.setHint(hint);f.setTextSize(15);f.setInputType(type);f.setTypeface(Typeface.DEFAULT);f.setTextColor(UI.WHITE);f.setHintTextColor(0x80ffffff);f.setBackground(null);a.pad(f,12,0);
        TextView go=a.add(row,a.tap(a.label(action,14,UI.WHITE),()->{String text=f.getText().toString();f.setText("");done.accept(text);}),-2,-1);
        go.setPadding(a.dp(17),0,a.dp(17),0);go.setBackground(a.gradient(0xffff4f76,0xffff2753,19));
        return f;
    }
    void badge(LinearLayout l,int glyph,int colour,int size){
        ImageView v=a.add(l,a.icon(glyph,UI.WHITE,6),size,size);
        v.setBackground(UI.shape(colour,a.dp(size*.32f),0));v.setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_NO);
    }

    // The sheet
    void banner(boolean showing){
        header.animate().alpha(showing?0:1).setDuration(150).start();
        header.setImportantForAccessibility(showing?IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS:IMPORTANT_FOR_ACCESSIBILITY_AUTO);
    }
    void hideKeyboard(){a.getSystemService(android.view.inputmethod.InputMethodManager.class).hideSoftInputFromWindow(getWindowToken(),0);}
    void close(){
        if(a.settingsPanel!=this)return;
        a.player.trip.onChange=null;live=null;
        a.settingsPanel=null;hideKeyboard();
        surface.animate().translationY(a.dp(a.sh)).setDuration(260).setInterpolator(Design.EASE).withEndAction(()->a.root.removeView(this)).start();
        animate().alpha(0).setDuration(260).start();
    }
    public boolean onInterceptTouchEvent(MotionEvent event){
        if(event.getActionMasked()==0)origin=event.getY();
        return event.getActionMasked()==2&&origin<a.dp(margin+86)&&event.getY()-origin>a.dp(10)&&sc.getScrollY()==0;
    }
    public boolean onTouchEvent(MotionEvent e){
        if(e.getActionMasked()==2)surface.setTranslationY(Math.max(0,e.getY()-origin));
        if(e.getActionMasked()==1||e.getActionMasked()==3){
            if(origin<a.dp(margin)||surface.getTranslationY()>a.dp(98))close();
            else surface.animate().translationY(0).setDuration(260).setInterpolator(Design.SHEET).start();
        }
        return true;
    }
    static class Wash extends Drawable{
        final Paint paint=new Paint(Paint.ANTI_ALIAS_FLAG|Paint.DITHER_FLAG);final Main a;
        Wash(Main activity){a=activity;}
        Shader left,right;
        protected void onBoundsChange(Rect b){
            left=new RadialGradient(0,0,a.dp(410),0xff591732,0x00591732,Shader.TileMode.CLAMP);
            right=new RadialGradient(b.width(),0,a.dp(380),0xff0f3b4d,0x000f3b4d,Shader.TileMode.CLAMP);
        }
        public void draw(Canvas c){c.drawColor(0xff111113);paint.setShader(left);c.drawPaint(paint);paint.setShader(right);c.drawPaint(paint);}
        public void setAlpha(int a){} public void setColorFilter(ColorFilter f){} public int getOpacity(){return PixelFormat.OPAQUE;}
    }
    /** The groove from the launch, drawn again each time it is shown */
    static class Mark extends View{
        final Paint ink=new Paint(Paint.ANTI_ALIAS_FLAG);final Path path=new Path(),part=new Path();final PathMeasure measure=new PathMeasure();
        long began;
        Mark(UI a){super(a);ink.setStyle(Paint.Style.STROKE);ink.setStrokeCap(Paint.Cap.ROUND);}
        protected void onDraw(Canvas c){
            long now=android.os.SystemClock.uptimeMillis();if(began==0)began=now;
            float t=ValueAnimator.areAnimatorsEnabled()?(now-began)/1000f:9,turn=MarkShape.turn,pitch=MarkShape.pitch,line=MarkShape.line;
            float k=getWidth()/(MarkShape.right-MarkShape.left),arch=MarkShape.crown+turn,bowl=MarkShape.foot-turn;
            c.scale(k,k);c.translate(-MarkShape.left,-(MarkShape.top));
            ink.setStrokeWidth(line);ink.setShader(new LinearGradient(MarkShape.left,MarkShape.top,MarkShape.right,MarkShape.base,MarkShape.glow,null,Shader.TileMode.CLAMP));
            for(int i=0;i<3;i++){
                float shift=(1-i)*pitch,wide=turn+shift,tight=turn-shift,x=512-3*turn;
                path.rewind();path.moveTo(x-shift,MarkShape.foot);path.lineTo(x-shift,arch);
                bend(x+turn,arch,wide,180);path.lineTo(x+2*turn+shift,bowl);bend(x+3*turn,bowl,tight,-180);path.lineTo(x+4*turn-shift,arch);bend(x+5*turn,arch,wide,180);path.lineTo(x+6*turn+shift,MarkShape.foot);
                float f=Math.max(0,Math.min(1,(t-i*.05f)/1.1f));f=f*f*(3-2*f);if(f<=.001f)continue;
                measure.setPath(path,false);part.rewind();measure.getSegment(0,measure.getLength()*f,part,true);c.drawPath(part,ink);
            }
            if(t<1.3f)postInvalidateOnAnimation();
        }
        void bend(float x,float y,float r,float sweep){path.arcTo(x-r,y-r,x+r,y+r,180,sweep,false);}
    }
}
