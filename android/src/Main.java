package io.github.lucaperullo.musyca;

import android.app.*;
import android.content.*;
import android.content.pm.ActivityInfo;
import android.graphics.*;
import android.graphics.drawable.*;
import android.os.*;
import android.view.*;
import android.widget.*;
import android.text.*;
import android.net.Uri;
import java.io.*;
import java.util.*;
import org.json.*;

public class Main extends UI {
    float lensCenter=-1,lensLift;
    long pressedTabAt;
    Glass shell;LiquidRoot root;ScrollView scroll;
    LinearLayout body,results;final List<HorizontalScrollView> shelves=new ArrayList<>();
    Panel panel;
    Speakers speakers;
    Alerts alerts;
    SettingsPanel settingsPanel;
    boolean visible;
    final Runnable monitor=new Runnable(){public void run(){
        if(speakers!=null){speakers.poll();speakers.tick();}
        handler.postDelayed(this,700);
    }};
    Mix detail,picking;
    int tab,filter,sort,requestID;
    String[] tabs={"Library","Discover","Favourites","Search"};
    boolean expanded,wide,loading,connected,dirtyUI;
    int[] icons={R.drawable.ic_library_stack,R.drawable.ic_sparkles_fill,R.drawable.ic_heart_fill,R.drawable.ic_search};
    String query="",focus="",error="";
    List<Song> suggestions=new ArrayList<>(),found=new ArrayList<>();
    final Handler handler=new Handler(Looper.getMainLooper());
    final ServiceConnection connection=new ServiceConnection(){
        public void onServiceConnected(ComponentName n,IBinder b){
            player=((Playback.Link)b).player();db=player.db;speakers=new Speakers(Main.this);player.speakerListener=speakers::receive;player.notifyUI=Main.this::update;player.hearts.onChange=Main.this::updateHearts;
            player.alert=Main.this::toast;
            player.notice=alerts::show;
            player.warn=(title,detail)->alerts.show(title,detail,null,R.drawable.ic_triangle_alert,null,null);
            player.hearts.remoteChange=(song,added)->{
                if(alerts.enabled("sharedNotices"))alerts.show(added?"New shared favourite":"Removed from Favourites",song.title,song,R.drawable.ic_heart_fill,null,null);
            };
            player.homesChanged=Main.this::homesChanged;player.homeReached=()->sync(false);player.madeChanged=Main.this::madeChanged;
            player.joinedHome=Main.this::joined;player.asksCode=Main.this::askHomeCode;player.tookHere=Main.this::tookHere;
            player.homeStays=Main.this::stays;player.homeLost=Main.this::showLost;
            began=SystemClock.elapsedRealtime();handler.postDelayed(Main.this::makeMixes,20000);
            handler.postDelayed(()->{if(visible)Updates.look(Main.this,false);},9000);
            Updates.recall(Main.this);
            // The first song needn't wait for the player to start.
            handler.postDelayed(()->{if(player!=null)Engine.ahead(player,null);},1000);
            player.room.visible(visible);update();sync(false);homesChanged();
        }
        public void onServiceDisconnected(ComponentName n){player=null;}
    };
    protected void onCreate(Bundle b){
        super.onCreate(b);
        shell=new Glass(this);root=new LiquidRoot(this);root.addView(shell);alerts=new Alerts(this,root);setContentView(alerts);
        if(b==null)Opening.show(this,()->db!=null&&!db.syncing);else getWindow().setBackgroundDrawableResource(R.color.app);
        root.setOnApplyWindowInsetsListener((v,insets)->{
            int a=insets.getSystemWindowInsetTop(),z=insets.getSystemWindowInsetBottom();
            if(Build.VERSION.SDK_INT>=30){Insets safe=insets.getInsets(WindowInsets.Type.systemBars()|WindowInsets.Type.displayCutout());a=safe.top;z=safe.bottom;}
            int t=Math.round(a/getResources().getDisplayMetrics().density),bt=Math.round(z/getResources().getDisplayMetrics().density);
            if(sideways())return insets;
            if(t!=top||bt!=bottom){top=t;bottom=bt;v.post(()->render(false));}
            return insets;
        });
        root.addOnLayoutChangeListener((v,l,t,r,bottomEdge,ol,ot,or,ob)->{
            float scale=getResources().getDisplayMetrics().density;
            int w=Math.round(v.getWidth()/scale),h=Math.round(v.getHeight()/scale);
            if(sideways())return;
            if(w>0&&h>0&&(w!=sw||sh==0)){sw=w;sh=h;render(false);}
        });
        connected=bindService(new Intent(this,Playback.class),connection,BIND_AUTO_CREATE);
        if(Build.VERSION.SDK_INT>=33)getOnBackInvokedDispatcher().registerOnBackInvokedCallback(0,this::back);
    }
    // ---- Karaoke across the whole screen
    Stage stage;
    /** Asked for with the button while the phone stands, or closed by hand while it lies on its side */
    private boolean stageAsked,stageClosed;
    private int turns=-2;
    private OrientationEventListener tilt;
    boolean sideways(){return getResources().getConfiguration().orientation==android.content.res.Configuration.ORIENTATION_LANDSCAPE;}
    /** Which ways the screen may turn right now: with a song also on its side, if the phone's own setting lets it. */
    void turns(){
        boolean song=player!=null&&player.song!=null&&!player.song.podcast;
        if(!song)stageAsked=false;
        int way=stageAsked?ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE:
            song&&!stageClosed&&settingsPanel==null?ActivityInfo.SCREEN_ORIENTATION_USER:ActivityInfo.SCREEN_ORIENTATION_PORTRAIT;
        if(way!=turns){turns=way;setRequestedOrientation(way);}
        boolean watch=visible&&(stageAsked||stageClosed);
        if(watch&&tilt==null)tilt=new OrientationEventListener(this){public void onOrientationChanged(int angle){
            if(angle<0)return;
            boolean side=angle>65&&angle<115||angle>245&&angle<295,up=angle<25||angle>335;
            if(up&&stageClosed){stageClosed=false;turns();}
            // The phone's own setting decides again once it lies as the picture does.
            if(side&&stageAsked&&android.provider.Settings.System.getInt(getContentResolver(),"accelerometer_rotation",0)==1){stageAsked=false;turns();}
        }};
        if(tilt!=null){if(watch)tilt.enable();else tilt.disable();}
    }
    void askStage(boolean open){stageAsked=open;stageClosed=!open;turns();}
    public void onConfigurationChanged(android.content.res.Configuration now){
        super.onConfigurationChanged(now);
        if(sideways()&&player!=null&&player.song!=null){
            if(stage==null){
                getSystemService(android.view.inputmethod.InputMethodManager.class).hideSoftInputFromWindow(root.getWindowToken(),0);
                stage=new Stage(this);root.addView(stage,new FrameLayout.LayoutParams(-1,-1));bars(false);
            }
        }else if(stage!=null){
            Stage old=stage;stage=null;root.removeView(old);old.closed();bars(true);
            if(expanded)panel.update();else render(false);
        }else if(!sideways()&&sw>0&&Math.abs(now.screenWidthDp-sw)>8)recreate();
    }
    private void bars(boolean shown){
        if(Build.VERSION.SDK_INT>=30){
            WindowInsetsController c=getWindow().getInsetsController();if(c==null)return;
            c.setSystemBarsBehavior(WindowInsetsController.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE);
            if(shown)c.show(WindowInsets.Type.systemBars());else c.hide(WindowInsets.Type.systemBars());
        }else getWindow().getDecorView().setSystemUiVisibility(shown?1792:1792|View.SYSTEM_UI_FLAG_FULLSCREEN|View.SYSTEM_UI_FLAG_HIDE_NAVIGATION|View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY);
    }
    public void onBackPressed(){back();}
    void back(){
        if(stage!=null){askStage(false);return;}
        if(settingsPanel!=null){settingsPanel.close();return;}
        if(expanded){if(panel.mode!=0)panel.mode(0);else closePlayer();}
        else if(picking!=null){detail=picking;picking=null;tab=0;query="";render(true);}
        else if(detail!=null){detail=null;render(true);}
        else if(tab==3&&show!=null){show=null;render(true);}
        else if(tab!=0)showTab(0);else moveTaskToBack(true);
    }
    protected void onDestroy(){
        if(player!=null){player.trip.onChange=null;player.notifyUI=null;player.speakerListener=null;player.hearts.onChange=null;player.hearts.remoteChange=null;player.alert=null;player.warn=null;player.notice=null;player.homesChanged=player.homeReached=player.madeChanged=player.tookHere=player.homeStays=player.homeLost=null;player.joinedHome=null;player.asksCode=null;}handler.removeCallbacksAndMessages(null);if(connected)unbindService(connection);super.onDestroy();
    }
    final Runnable refresh=new Runnable(){public void run(){if(db!=null&&db.paired())sync(false);handler.postDelayed(this,20000);}};
    protected void onResume(){super.onResume();visible=true;if(player!=null)player.room.visible(true);if(feed!=null)feed.maybeLoad();handler.post(monitor);handler.postDelayed(refresh,15000);handler.post(offer);if(tab==0)makeMixes();showLost();Updates.back(this);if(player!=null)handler.postDelayed(()->{if(visible&&player!=null)Updates.look(this,false);},9000);}
    protected void onPause(){visible=false;if(tilt!=null)tilt.disable();if(player!=null)player.room.visible(false);handler.removeCallbacks(monitor);handler.removeCallbacks(refresh);super.onPause();}
    Song drawnSong;
    boolean drawnPlaying,drawnOnline;
    String drawnLine="";
    int drawnRoute=-1;
    void update(){
        if(player==null)return;
        turns();
        if(stage!=null){if(player.song!=null)stage.update();dirtyUI=true;if(!expanded)drawnSong=null;return;}
        if(settingsPanel!=null)settingsPanel.update();
        if(player.song==null&&expanded)closePlayer();
        boolean changed=!Objects.equals(drawnSong,player.song)||drawnPlaying!=player.playing||
            drawnRoute!=player.route||drawnOnline!=db.online;
        if(!expanded&&!changed&&!drawnLine.equals(player.byline())){refreshDock();return;}
        if(expanded){panel.update();dirtyUI|=changed;}
        else if(changed||shell.page==null){if(tab!=3)render(false);else refreshDock();}
    }
    void sync(boolean manual){
        if(!db.paired()||db.syncing)return;
        db.syncing=true;int version=db.version,era=db.era;
        JSONArray changes=new JSONArray();for(Mix m:db.mixes)if(db.dirty.contains(m.id))changes.put(m.json());
        JSONObject req=Store.obj("changes",changes,"deleted",new JSONArray(db.deleted),"house",db.houseVersion),about=db.about();
        if(about!=null)Store.put(req,"about",about);
        List<Song> local=new ArrayList<>(db.files);
        Store.serial.execute(()->{
            try{
                Set<String> uploaded=new HashSet<>();
                for(Song s:local)if(s.pending){if(!s.key.equals(new JSONObject(db.home("upload",null,s)).getString("key")))throw new IOException("Upload verification failed");uploaded.add(s.key);}
                List<Song> files=Song.read(new JSONArray(db.home("songs",null,null)));
                // An older home only sends this device's own playlists.
                Object answer=new JSONTokener(db.home("playlists",req,null)).nextValue();
                JSONObject both=answer instanceof JSONObject?(JSONObject)answer:null;
                List<Mix> lists=Mix.read(both==null?(JSONArray)answer:both.getJSONArray("own"));
                runOnUiThread(()->{
                    if(era!=db.era)return;
                    boolean needs=!db.online||files.size()!=db.files.size()||!uploaded.isEmpty()||!files.containsAll(db.files);
                    db.online=true;db.syncing=false;
                    for(Song s:db.files)if(!files.contains(s)&&db.file(s).exists()){if(uploaded.contains(s.key))s.pending=false;files.add(s);}
                    db.files.clear();db.files.addAll(files);
                    if(db.keepHouse(both==null?null:both.optJSONObject("house"))){
                        needs=true;
                        if(detail instanceof Store.Theirs)detail=db.theirs(detail.id);
                    }
                    if(db.version==version){
                        boolean diff=lists.size()!=db.mixes.size();
                        if(!diff)for(int i=0;i<lists.size();i++)if(!lists.get(i).json().toString().equals(db.mixes.get(i).json().toString())){diff=true;break;}
                        if(diff&&picking==null){
                            db.mixes.clear();db.mixes.addAll(lists);
                            if(detail!=null&&detail.own())detail=lists.stream().filter(m->m.id.equals(detail.id)).findFirst().orElse(null);
                            needs=true;
                        }
                        db.dirty.clear();db.deleted.clear();
                    }
                    db.save();if(speakers!=null)speakers.poll();if(manual)toast("Connected to your home");if((needs||manual)&&!expanded){if(tab!=3)render(false);else resultsView();}
                    if(db.version!=version)sync(false);
                });
            }catch(Exception e){runOnUiThread(()->{
                if(era!=db.era)return;
                boolean was=db.online;db.syncing=false;db.online=player!=null&&player.room.recent();if(manual)toast("Connection failed · "+e.getMessage());
                if(was&&tab==0&&!expanded)render(false);
            });}
        });
    }
    void showTab(int value){
        if(value!=3)picking=null;
        requestID++;detail=null;tab=value;query="";found.clear();shows.clear();show=null;filter=0;render(true);
        if(tab==3&&player!=null)Engine.ahead(player,null);
        if(tab==1&&suggestions.isEmpty()&&!loading)radio();
        if(tab==0)makeMixes();
    }
    void render(boolean reset){
        if(db==null||sw==0||isDestroyed())return;
        int y=reset||scroll==null?0:scroll.getScrollY();
        List<Integer> across=new ArrayList<>();if(!reset)for(HorizontalScrollView s:shelves)across.add(s.getScrollX());
        DiscoveryList oldFeed=feed;
        feed=null;
        scroll=new ScrollView(this);scrollRate(scroll);scroll.setVerticalScrollBarEnabled(false);
        body=box(false);body.setPadding(dp(20),dp(Math.max(top+8,Math.round(sh*.075f))),dp(20),dp(bottom+(player.song==null?112:186)));
        scroll.addView(body);shelves.clear();
        List<Song> source=detail!=null?detail.songs:tab==0?db.files:tab==1?suggestions:tab==2?db.hearts:db.recent;
        if(tab!=1||detail!=null)Design.wash(this,db,scroll,source.isEmpty()?null:source.get(0),false);
        if(detail!=null)playlist();else{
            LinearLayout header=add(body,box(true),-1,50);
            // A narrow phone with several buttons gets a smaller title, not a cut one.
            add(header,text(picking!=null?"Add songs":tabs[tab],34,WHITE,735),0,-1).setAutoSizeTextTypeUniformWithConfiguration(24,34,1,android.util.TypedValue.COMPLEX_UNIT_SP);
            if(tab==0){
                add(header,circle("Import music",R.drawable.ic_plus,true,()->choose(11)),44,44);gear(header);
                library();
            }else if(tab==1){
                add(header,circle("Refresh mix",R.drawable.ic_rotate_cw,false,this::radio),44,44);gap(header,10);
                add(header,circle("Tune mix",R.drawable.ic_sliders_horizontal,wide,()->{
                    List<String> names=new ArrayList<>(List.of(wide?"All artists":"New artists only","Reset discovery learning",
                        continuous()?"Turn off continuous feed":"Turn on continuous feed"));
                    if(!db.hidden.isEmpty())names.add("Restore hidden songs");
                    menu("Tune mix",names,i->{
                        if(i==0)wide=!wide;
                        else if(i==1){DiscoveryTaste.reset(db);focusSong=null;}
                        else if(i==3){db.hidden.clear();db.save();}
                        else{
                            db.prefs.edit().putBoolean("continuousDiscovery",!continuous()).apply();
                            render(false);
                            return;
                        }
                        radio();
                    });
                }),44,44);
                gear(header);
                discover();
                scroll.removeView(body);
                scroll=null;
                feed=new DiscoveryList(this,body);
                Design.wash(this,db,feed,source.isEmpty()?null:source.get(0),false);
                int first=oldFeed==null?0:oldFeed.getFirstVisiblePosition();
                int offset=oldFeed==null||oldFeed.getChildCount()==0?0:oldFeed.getChildAt(0).getTop();
                shell.install(feed,dock());
                if(!reset&&oldFeed!=null)feed.setSelectionFromTop(first,offset);
                return;
            }else if(tab==2){
                add(header,circle("Search favourites",findFavourites?R.drawable.ic_x:R.drawable.ic_search,false,()->{
                    findFavourites=!findFavourites;query="";render(false);
                }),44,44);gap(header,10);
                add(header,circle("Sort",R.drawable.ic_list_filter,false,()->menu("Favourites",i->{sort=i;render(true);},"Recently added","Title","Artist","On this phone")),44,44);
                gear(header);
                if(findFavourites){gap(body,11);searchBox("Find in Favourites");}
                else{
                    FrameLayout albums=add(body,new FrameLayout(this),-1,172);
                    albums.setClipChildren(false);
                    for(int i=Math.min(3,db.hearts.size())-1;i>=0;i--){
                        int shift=i==0?0:i==1?-55:55;
                        ImageView art=at(albums,cover(db.hearts.get(i),14),(sw-40-124)/2+shift,24+(i==0?0:7),124,124);
                        art.setRotation(i==0?0:i==1?-13:13);art.setElevation(dp(i==0?10:4));
                    }
                    if(db.hearts.isEmpty())at(albums,icon(R.drawable.ic_heart_fill,PINK,10),(sw-40-124)/2,24,124,124);
                    results=add(body,box(false),-1,-2);
                }
                favourites();
            }else if(show!=null&&picking==null){body.removeView(header);showPage();
            }else{
                if(picking!=null)add(header,tap(label("Done",16,PINK),this::back),58,44);
                gear(header);
                gap(body,14);searchBox(picking!=null?"Library or YouTube Music":talk()?"Shows or episodes on YouTube Music":"Songs or artists on YouTube Music");resultsView();
            }
        }
        shell.install(scroll,dock());
        ScrollView target=scroll;List<HorizontalScrollView> rows=new ArrayList<>(shelves);
        target.getViewTreeObserver().addOnPreDrawListener(new ViewTreeObserver.OnPreDrawListener(){
            public boolean onPreDraw(){
                if(target.getViewTreeObserver().isAlive())target.getViewTreeObserver().removeOnPreDrawListener(this);
                if(scroll==target){target.scrollTo(0,y);for(int i=0;i<Math.min(rows.size(),across.size());i++)rows.get(i).scrollTo(across.get(i),0);}
                return true;
            }
        });
        // The lens animates the selection. Keep the new page opaque from its first frame.
    }
    void refreshDock(){if(shell.page!=null){shell.removeView(shell.dock);shell.dock=dock();shell.addView(shell.dock);}}
    LinearLayout dock(){
        drawnSong=player.song;drawnLine=player.byline();drawnPlaying=player.playing;drawnRoute=player.route;drawnOnline=db.online;
        LinearLayout l=box(false);
        FrameLayout.LayoutParams lp=new FrameLayout.LayoutParams(-1,-2,Gravity.BOTTOM);
        lp.setMargins(dp(21),0,dp(21),dp(Math.max(22,bottom+2)));l.setLayoutParams(lp);
        if(player.song!=null){
            Song s=player.song;
            LinearLayout mini=add(l,tap(box(true),this::openPlayer),-1,47,0,0,0,7);
            add(mini,cover(s,8),40,40,12,0,11,0);
            LinearLayout meta=add(mini,box(false),0,-2);
            add(meta,text(s.title,15,WHITE,600),-1,19);
            add(meta,text(player.byline(),12,GREY,450),-1,16);
            add(mini,heart(s),44,44);
            add(mini,button("Play or pause",player.playing?R.drawable.ic_pause_fill:R.drawable.ic_play_fill,WHITE,11,player::toggle),44,44);
            add(mini,button("Next",R.drawable.ic_skip_forward_fill,WHITE,10,()->player.skip(1)),44,44,0,0,8,0);
        }
        add(l,new TabLens(this),-1,62);
        return l;
    }
    /** Settings: at the top right of every tab, always in the same spot */
    void gear(LinearLayout header){
        gap(header,10);add(header,circle("Settings",R.drawable.ic_settings,false,this::settings),44,44);
    }
    void library(){
        LinearLayout output=add(body,box(true),-1,32);
        LinearLayout route=add(output,tap(box(true),this::route),-2,32);
        add(route,text("●",10,db.online?0xff30dfce:GREY,500),14,-1);
        // A song that is here, such as a file only this phone has, plays here whatever output is chosen.
        boolean here=player.route==1||!db.online||player.song!=null&&!player.remote;
        add(route,text(player.tv!=null?player.tv.name:here?"This phone":db.prefs.getString("homeName","Laptop speakers"),13,GREY,500),-2,-1);
        add(route,icon(R.drawable.ic_chevron_down,GREY,5),25,25);
        List<Nearby.Home> near=player.near();drawnHomes=drawing(near);
        if(!near.isEmpty()){
            Nearby.Home home=near.get(0);gap(output,8);
            TextView join=add(output,tap(label(player.joining!=null?"Joining…":"Join "+home.name,13,PINK),()->join(home)),-2,30);
            join.setMaxWidth(dp(Math.max(100,sw-190)));pad(join,13,0);join.setBackground(shape(SOFT,dp(16),0));
        }
        if(player.remote){
            gap(output,8);TextView back=add(output,tap(label(player.fetching?"Fetching…":"Play here",13,WHITE),player::playHere),-2,30);
            pad(back,13,0);back.setBackground(shape(SOFT,dp(16),0));
        }
        if(db.online){gap(body,6);speakers.attach(body);}
        gap(body,db.online?15:13);
        if(!db.made.isEmpty()&&(!db.hearts.isEmpty()||!db.plays.isEmpty())){
            add(body,text("Made for you",23,WHITE,700),-1,48);gap(body,11);
            LinearLayout cards=horizontal();
            List<Song> faces=faces();
            for(int i=0;i<db.made.size();i++){
                Store.Made m=db.made.get(i);onShelf(cards,m,record(faces.get(i)),162,m.detail);
            }
            gap(body,19);
        }
        LinearLayout title=add(body,box(true),-1,48);
        add(title,tap(text("Playlists  ›",23,WHITE,700),this::listMenu),0,-1);
        add(title,tintButton(tap(label("＋ New",15,PINK),()->editName(null,List.of())),0),72,50);
        gap(body,11);
        if(db.mixes.isEmpty()){
            TextView t=add(body,tap(label("＋   Create your first playlist",16,WHITE),()->editName(null,List.of())),-1,76);t.setBackground(shape(SOFT,dp(18),0));
        }else{
            LinearLayout row=horizontal();
            for(Mix m:db.mixes)onShelf(row,m,mosaic(m,148),148,summary(m)).setOnLongClickListener(v->{options(m);return true;});
        }
        gap(body,19);
        for(Store.Mate mate:db.house){
            add(body,text("From "+mate.name,23,WHITE,700),-1,48);gap(body,11);
            LinearLayout row=horizontal();for(Mix m:mate.lists)onShelf(row,m,mosaic(m,148),148,summary(m));
            gap(body,19);
        }
        LinearLayout h=add(body,box(true),-1,49);
        add(h,text(new String[]{"Songs","On this phone","Home server"}[filter],23,WHITE,700),0,-1);
        add(h,button("Find in library",R.drawable.ic_search,WHITE,11,()->{query="";findLibrary=!findLibrary;render(false);}),44,44);
        add(h,button("Filter",R.drawable.ic_list_filter,WHITE,10,()->menu("Library",i->{filter=i;render(false);},"All songs","On this phone","Home server")),44,44);
        if(findLibrary)searchBox("Find in Library");else results=add(body,box(false),-1,-2);
        libraryRows();
    }
    /** A cover with what it is below, in letters that can be read on every background */
    LinearLayout onShelf(LinearLayout row,Mix m,View picture,int size,String detail){
        LinearLayout card=add(row,tap(box(false),()->{this.detail=m;render(true);}),size,-2,0,0,14,0);card.setContentDescription(m.name+". "+detail);
        ((LinearLayout.LayoutParams)card.getLayoutParams()).gravity=Gravity.TOP;
        add(card,picture,size,size);gap(card,9);
        TextView name=add(card,text(m.name,16,WHITE,640),-1,-2),line=add(card,text(detail,13,PALE,460),-1,-2,0,2,0,0);
        for(TextView t:new TextView[]{name,line}){t.setSingleLine(false);t.setMaxLines(2);t.setEllipsize(android.text.TextUtils.TruncateAt.END);}
        return card;
    }
    boolean findLibrary,findFavourites;
    void libraryRows(){
        results.removeAllViews();ArrayList<Song> list=new ArrayList<>();
        for(Song s:db.files)if((filter==0||filter==1&&db.file(s).exists()||filter==2&&!s.remote.isEmpty())&&(!findLibrary||matches(s)))list.add(s);
        if(list.isEmpty())empty(results,db.files.isEmpty()?"Add music from Files, or find a song in Search.":"No matching songs","Add Music",()->choose(11));
        else songs(results,list,true);
    }
    String summary(Mix m){int secs=0;for(Song s:m.songs)secs+=s.seconds;return m.songs.size()+(m.songs.size()==1?" song":" songs")+" · "+(secs>=3600?secs/3600+"h ":"")+(secs/60%60)+" min";}
    LinearLayout horizontal(){
        HorizontalScrollView shelf=add(body,new HorizontalScrollView(this),-1,-2,-20,0,-20,0);shelves.add(shelf);shelf.setHorizontalScrollBarEnabled(false);scrollRate(shelf);
        LinearLayout l=box(true);pad(l,20,0);shelf.addView(l);return l;
    }
    private List<Song> soon=List.of();
    private final Runnable askSoon=()->{if(player!=null&&visible)Engine.likely(player,soon);};
    /** Songs of this page that are likely picked next. A page only passed by asks for none. */
    void soon(List<Song> songs,int most){
        soon=new ArrayList<>(songs.subList(0,Math.min(most,songs.size())));
        handler.removeCallbacks(askSoon);handler.postDelayed(askSoon,600);
    }
    void actions(LinearLayout parent,List<Song> group){
        soon(group,2);
        LinearLayout line=add(parent,box(true),-1,48,0,6,0,12);
        for(int i=0;i<2;i++){
            boolean shuffle=i==1;
            LinearLayout b=add(line,tap(box(true),()->{List<Song> a=new ArrayList<>(group);if(shuffle)Collections.shuffle(a);play(a,0,tab==1&&detail==null?mixGoesOn():null,false);}),0,-1);
            b.setTag("optical");b.setGravity(Gravity.CENTER);b.setBackground(shuffle?shape(SOFT,dp(30),0):gradient(0xffff547e,0xfff51c46,30));
            add(b,icon(shuffle?R.drawable.ic_shuffle:R.drawable.ic_play_fill,WHITE,0),18,18);gap(b,7);
            add(b,label(shuffle?"Shuffle":"Play",17,WHITE),-2,-1);if(!shuffle)gap(line,12);
        }
    }
    void songs(LinearLayout parent,List<Song> group,boolean buttons){
        if(group.isEmpty())return;
        if(buttons)actions(parent,group);
        for(int i=0;i<group.size();i++){
            int index=i;Song s=group.get(i);boolean picked=picking!=null&&picking.songs.contains(s);
            LinearLayout row=add(parent,tap(box(true),()->{
                if(picking!=null){if(!picked){picking.songs.add(s);save(picking);resultsView();}}
                else if(tab==1&&detail==null&&feed!=null){
                    int offset=feed.shown.indexOf(s);
                    if(offset>=0)playMix(new ArrayList<>(feed.shown.subList(offset,feed.shown.size())),0);
                }else play(group,index);
            }),-1,71);
            row.setOnLongClickListener(v->{songMenu(s);return true;});
            add(row,cover(s,10),55,55);gap(row,13);
            LinearLayout words=add(row,box(false),0,-2);
            add(words,text(s.title,16.5f,s.equals(player.song)?PINK:WHITE,530),-1,23);
            String prefix=s.pending?"↑  ":!s.online()&&db.file(s).exists()?"↓  ":"";
            add(words,text(prefix+s.artist,14,GREY,400),-1,21);
            if(picking!=null)add(row,icon(picked?R.drawable.ic_check:R.drawable.ic_plus,PINK,11),44,44);
            else{
                if(detail!=null&&detail.picks.contains(s.key))add(row,icon(R.drawable.ic_sparkles_fill,PINK,3),20,20);
                if(tab==3&&db.online&&(s.online()||!db.live(s).remote.isEmpty()))
                    add(row,tintButton(button("Add to home queue",R.drawable.ic_add_circle,PINK,11,()->speakers.enqueue(s)),3),44,44);
                add(row,heart(s),tab==1?39:42,44);
                if(tab==1&&detail==null)add(row,thumb(s,0xb0ffffff),35,44);
                if(tab==0&&detail==null||tab==1){
                    add(row,button("Song options",R.drawable.ic_ellipsis,tab==1?PINK:WHITE,9,()->songMenu(s)),38,42);
                }
            }
            if(tab==3&&s.podcast&&!s.reason.isEmpty())add(parent,text(s.reason,12,GREY,400),-1,20,68,-7,0,5);
            if(tab==1&&!s.reason.isEmpty()){
                add(parent,text("✦  "+s.reason,12,GREY,400),-1,20,68,-3,0,7);
                add(parent,new View(this),-1,1,68,0,0,0).setBackgroundColor(0x20ffffff);
            }
        }
    }
    final Map<ImageView,Song> visibleHearts=new WeakHashMap<>();
    void updateHearts(){
        if(settingsPanel!=null)settingsPanel.update();
        for(Map.Entry<ImageView,Song> entry:visibleHearts.entrySet()){
            ImageView v=entry.getKey();
            if(v==null||!v.isAttachedToWindow())continue;
            boolean liked=player.hearts.contains(entry.getValue());
            String label=liked?"Remove favourite":"Favourite";
            if(label.contentEquals(v.getContentDescription()))continue;
            v.setImageResource(liked?R.drawable.ic_heart_fill:R.drawable.ic_heart);
            v.setColorFilter(liked?PINK:WHITE);v.setContentDescription(label);
            v.setScaleX(.78f);v.setScaleY(.78f);
            v.animate().alpha(1).scaleX(1).scaleY(1).setInterpolator(TabLens.spring(39,.55,.27)).setDuration(270).start();
        }
        if(tab==2){
            if(expanded)dirtyUI=true;
            else if(findFavourites)favourites();else render(false);
        }
    }
    ImageView heart(Song s){
        boolean liked=player.hearts.contains(s);
        ImageView view=button(liked?"Remove favourite":"Favourite",liked?R.drawable.ic_heart_fill:R.drawable.ic_heart,liked?PINK:WHITE,11,()->{
            boolean adding=player.hearts.toggle(s);
            if(adding)DiscoveryTaste.learn(db,s,DiscoveryTaste.Signal.LIKE);
            if(adding&&db.dislikes.contains(s.key))db.dislikes(db.dislikes.without(s.key));
            alerts.show(adding?"Added to Favourites":"Removed from Favourites",s.title,s,R.drawable.ic_heart_fill,"Undo",()->{
                if(player.hearts.contains(s)==adding){player.hearts.toggle(s);updateHearts();}
            });
            if(adding&&s.online()&&db.online&&!db.localHostOnly())player.room.request(speakers.saveCommand(s,false),null);
            if(adding&&!s.online()&&!db.file(s).exists())download(s);
            updateHearts();
        });
        visibleHearts.put(view,s);return view;
    }

    // ---- Dislikes
    ImageView thumb(Song s,int tint){
        boolean on=db.dislikes.contains(s.key);
        ImageView view=button(on?"Allow again":"Dislike",on?R.drawable.ic_thumbs_down_fill:R.drawable.ic_thumbs_down,on?WHITE:tint,9,()->{if(db.dislikes.contains(s.key))allow(s);else dislike(s);});
        if(s.podcast)view.setVisibility(View.INVISIBLE);
        return view;
    }
    void dislike(Song s){
        if(s.podcast)return;
        Dislikes before=db.dislikes;boolean liked=player.hearts.contains(s);
        if(liked){player.hearts.toggle(s);updateHearts();}
        db.weigh();db.dislikes(db.dislikes.with(s));
        DiscoveryTaste.learn(db,s,DiscoveryTaste.Signal.HIDE);
        boolean gone=db.dislikes.gone(s.artist);
        outOfSight(s);
        alerts.show(gone?"No more "+s.artist:"It won’t come up again",gone?"You disliked several of these":"Songs like it come up less",s,0,"Undo",()->{
            db.dislikes(before);if(liked&&!player.hearts.contains(s)){player.hearts.toggle(s);updateHearts();}
            redrawSongs();
        });
        // Its kind: what YouTube would play after it
        Store.io.execute(()->{
            try{
                Song from=s;
                if(!from.online()){List<Song> found=Catalog.request(StandIn.query(s),null);if(found.isEmpty())return;from=found.get(0);}
                List<Song> kin=Catalog.request("",from);
                runOnUiThread(()->{if(db.dislikes.contains(s.key))db.dislikes(db.dislikes.learned(s.key,kin));});
            }catch(Exception away){android.util.Log.w("Dislikes","No similar songs right now");}
        });
    }
    void turnOff(Song s){
        Dislikes before=db.dislikes;db.dislikes(before.off(s.artist));
        outOfSight(null);
        alerts.show("No more "+s.artist,"Allow it again in Settings",s,0,"Undo",()->{db.dislikes(before);redrawSongs();});
    }
    void allow(Song s){db.dislikes(db.dislikes.without(s.key));redrawSongs();}
    /** What is unwelcome now leaves the playlists made for this person and the queue here. */
    private void outOfSight(Song disliked){
        for(Store.Made m:db.made)m.songs.removeIf(db::unwelcome);
        db.saveMade();
        // In a list the person chose, only the disliked songs themselves
        boolean fromApp=player.source!=null;
        player.leaveOut(item->fromApp?db.unwelcome(item):db.dislikes.contains(item.key));
        redrawSongs();
    }
    private void redrawSongs(){
        if(settingsPanel!=null)settingsPanel.fill();
        if(expanded){dirtyUI=true;if(panel!=null)panel.refresh();}else render(false);
    }
    void play(List<Song> songs,int i){play(songs,i,null,true);}
    void playMix(List<Song> songs,int i){play(songs,i,mixGoesOn(),true);}
    /** From Discover: when its songs run out, the mix grows and the music goes on. */
    private Playback.Source mixGoesOn(){return done->{
        if(!continuous()||suggestions.isEmpty()){done.accept(List.of());return;}
        waiters.add(done);if(!loading)fetchRadio(true);
    };}
    final List<java.util.function.Consumer<List<Song>>> waiters=new ArrayList<>();
    void answer(List<Song> songs){
        List<java.util.function.Consumer<List<Song>>> all=new ArrayList<>(waiters);waiters.clear();
        for(java.util.function.Consumer<List<Song>> done:all)done.accept(songs);
    }
    /** `picked`: this very song was tapped, and not the button for the whole list */
    void play(List<Song> songs,int i,Playback.Source source,boolean picked){
        player.source=source;if(picked)player.play(songs,i,tab==3&&show==null);else player.playAll(songs);openPlayer();
        if(tab==1&&i>=0&&i<songs.size()){
            Song choice=songs.get(i);
            handler.postDelayed(()->{
                if(player!=null&&choice.equals(player.song)&&player.playing&&!player.loading&&
                    player.position()>=25000&&player.position()<=45000)
                    DiscoveryTaste.learn(db,choice,DiscoveryTaste.Signal.FINISH);
            },35000);
        }
    }
    void empty(LinearLayout p,String msg,String button,Runnable r){
        TextView t=add(p,label(msg,16,GREY),-1,-2,14,38,14,12);t.setSingleLine(false);
        if(r!=null)add(p,tap(label(button,17,PINK),r),-1,46);
    }
    boolean matches(Song song){return (song.title+" "+song.artist).toLowerCase(Locale.ROOT).contains(query.toLowerCase(Locale.ROOT));}
    TextView transferStatus;
    void updateDownloads(){
        if(transferStatus==null)return;
        int all=0,stored=0,bad=0;
        for(Song song:db.hearts)if(song.online()){
            all++;
            if(speakers.saved.contains(song.video))stored++;
            if(speakers.failed.contains(song.video))bad++;
        }
        transferStatus.setVisibility(all>0?View.VISIBLE:View.GONE);
        String note=stored+" of "+all+" saved on server";
        if(bad>0)note+=" · "+bad+" unavailable";
        else if(stored<all&&speakers.status!=null)note+=" · Saving "+speakers.status.optInt("progress")+"%";
        transferStatus.setText(db.online?note:"Favourites sync when you get home");
    }
    void favourites(){
        results.removeAllViews();List<Song> a=new ArrayList<>();

        for(Song s:db.hearts)if(matches(s)&&(sort!=3||db.file(s).exists()))a.add(s);
        if(sort==1||sort==2)a.sort(Comparator.comparing(s->sort==1?s.title:s.artist,String.CASE_INSENSITIVE_ORDER));
        if(a.isEmpty())empty(results,"Tap a heart beside any song to keep it here.","Find music",()->showTab(3));else {
            if(!findFavourites)actions(results,a);
            transferStatus=add(results,text("",14,GREY,540),-1,34);updateDownloads();
            LinearLayout status=add(results,box(true),-1,55);
            add(status,text(a.size()==1?"1 song":a.size()+" songs",17,WHITE,650),0,-1);
            add(status,tap(label(sort==3?"✓  On phone":"⇩  On phone",14,sort==3?PINK:GREY),()->{sort=sort==3?0:3;favourites();}),-2,44);
            songs(results,a,false);
        }
    }
    void searchBox(String hint){
        LinearLayout bar=add(body,box(true),-1,49);
        bar.setBackground(shape(0x14ffffff,dp(16),0x0bffffff));
        Design.continuous(bar,dp(16),false);
        add(bar,icon(R.drawable.ic_search,GREY,1),20,20,14,0,9,0);
        EditText field=add(bar,new EditText(this),0,49);
        field.setBackground(null);pad(field,0,0);
        ImageView clear=add(bar,tintButton(button("Clear search",R.drawable.ic_x,GREY,14,()->field.setText("")),3),43,42,0,0,9,0);
        clear.setVisibility(query.isEmpty()?View.GONE:View.VISIBLE);
        field.setOnFocusChangeListener((v,active)->bar.setBackground(shape(0x14ffffff,dp(16),active?0x9fff375f:0x0bffffff)));
        field.setSingleLine();field.setHint(hint);field.setHintTextColor(GREY);
        field.setTextSize(16);field.setTextColor(WHITE);field.setText(query);
        field.setImeOptions(3);field.setInputType(1|524288);field.setSelection(query.length());
        if(tab==3&&picking==null&&podcasts()){
            LinearLayout kinds=add(body,box(true),-1,39,0,14,0,0);
            for(int i=0;i<2;i++){
                boolean talk=i==1;
                TextView t=add(kinds,tap(label(talk?"Podcasts":"Songs",14,WHITE),()->{if(talking==talk)return;talking=talk;String text=query;found.clear();shows.clear();error="";requestID++;render(true);query=text;if(!text.isEmpty())lookUp(0);}),-2,39,0,0,8,0);
                pad(t,16,0);t.setBackground(shape(talking==talk?PINK:SOFT,dp(22),0));t.setSelected(talking==talk);
            }
        }
        results=add(body,box(false),-1,-2,0,tab==3?20:13,0,0);
        field.addTextChangedListener(new TextWatcher(){
            public void beforeTextChanged(CharSequence s,int a,int b,int c){}
            public void onTextChanged(CharSequence s,int a,int b,int c){}
            public void afterTextChanged(Editable s){
                query=s.toString().trim();clear.setVisibility(query.isEmpty()?View.GONE:View.VISIBLE);if(tab==0){libraryRows();return;}if(tab==2){favourites();return;}
                found.clear();shows.clear();error="";requestID++;resultsView();if(!query.isEmpty())lookUp(380);
            }
        });
    }
    void lookUp(int wait){
        int ticket=++requestID;String input=query;boolean talk=talk();
        handler.postDelayed(()->{if(ticket!=requestID||tab!=3)return;Store.io.execute(()->{
            try{
                List<Catalog.Show> some=talk?Catalog.shows(input):new ArrayList<>();
                List<Song> items=talk?Catalog.episodes(input):Catalog.request(input,null);
                runOnUiThread(()->{if(ticket==requestID&&tab==3){found=items;shows=some;if(picking==null)soon(items,3);error=items.isEmpty()&&some.isEmpty()?talk?"No podcasts found":"No songs found":"";resultsView();}});
            }catch(Exception ex){runOnUiThread(()->{if(ticket==requestID&&tab==3){error="Search unavailable. Check your connection.";resultsView();}});}
        });},wait);
    }

    // Podcasts
    List<Catalog.Show> shows=new ArrayList<>();
    Catalog.Show show;
    boolean talking,opening;
    boolean podcasts(){return db.prefs.getBoolean("podcasts",false);}
    boolean talk(){return talking&&picking==null&&podcasts();}
    void showRow(Catalog.Show s){
        LinearLayout row=add(results,tap(box(true),()->open(s)),-1,71);
        add(row,cover(s.face(),10),55,55);gap(row,13);
        LinearLayout words=add(row,box(false),0,-2);
        add(words,text(s.name,16.5f,WHITE,530),-1,23);add(words,text(s.by,14,GREY,400),-1,21);
        add(row,icon(R.drawable.ic_chevron_right,GREY,9),40,44);
    }
    void open(Catalog.Show s){
        getSystemService(android.view.inputmethod.InputMethodManager.class).hideSoftInputFromWindow(root.getWindowToken(),0);
        show=s;error="";render(true);if(s.episodes.isEmpty())episodes();
    }
    /** The next episodes of the open show */
    void episodes(){
        Catalog.Show from=show;if(opening||from==null)return;
        opening=true;error="";render(false);
        Store.io.execute(()->{
            Catalog.Show full=null;
            try{full=Catalog.load(from);}catch(Exception ignored){}
            Catalog.Show next=full;
            runOnUiThread(()->{
                opening=false;if(show!=from)return;
                if(next!=null)show=next;else error="Can’t reach the music catalogue.";
                if(tab==3)render(false);
            });
        });
    }
    void showPage(){
        LinearLayout line=add(body,box(true),-1,50);
        add(line,circle("Back",R.drawable.ic_chevron_left,false,this::back),43,43);
        add(line,new Space(this),0,1);gear(line);
        LinearLayout head=add(body,box(false),-1,-2);head.setGravity(Gravity.CENTER_HORIZONTAL);
        add(head,cover(show.face(),18),184,184,0,6,0,15);
        TextView name=add(head,label(show.name,25,WHITE),-1,-2);name.setSingleLine(false);name.setMaxLines(3);
        add(head,label(show.by,14,GREY),-1,27,0,3,0,0);gap(body,11);
        results=add(body,box(false),-1,-2);
        if(!show.episodes.isEmpty()){actions(results,show.episodes);songs(results,show.episodes,false);}
        if(opening)empty(results,"Loading…","",null);
        else if(!error.isEmpty())empty(results,error,"Try again",this::episodes);
        else if(!show.more.isEmpty())add(results,tap(label("Load more",17,PINK),this::episodes),-1,56);
        else if(show.episodes.isEmpty())empty(results,"No episodes here.","",null);
    }
    void resultsView(){
        results.removeAllViews();List<Song> items=new ArrayList<>();
        if(picking!=null)for(List<Song> source:List.of(db.files,db.hearts,db.recent))for(Song s:source)if(matches(s)&&!items.contains(s))items.add(s);
        boolean talk=talk();
        if(query.isEmpty()&&picking==null)for(Song r:db.recent)if(r.online()&&r.podcast==talk)items.add(r);
        for(Song s:found)if(!items.contains(s))items.add(s);
        if(!shows.isEmpty()&&talk){
            add(results,text("Shows",21,WHITE,700),-1,40);
            for(Catalog.Show s:shows.subList(0,Math.min(6,shows.size())))showRow(s);
            gap(results,16);
        }
        add(results,text(query.isEmpty()?(picking==null?"Recently Played":"Your music"):talk?"Episodes":"YouTube Music",21,WHITE,700),-1,40);
        if(items.isEmpty())empty(results,query.isEmpty()?talk?"Search for a show or an episode to get started.":"Search for a song or artist to get started.":error.isEmpty()?"Searching…":error,"",null);
        else songs(results,items,false);
    }


    void discover(){
        gap(body,14);LinearLayout chips=horizontal();chip(chips,"For You","");
        if(db.hearts.stream().anyMatch(Song::music))chip(chips,"Favourites","hearts");
        for(Mix m:db.mixes)if(m.songs.stream().anyMatch(Song::music))chip(chips,m.name,m.id);
        gap(body,14);
        if(focusSong!=null)add(body,tap(text("✕   More like "+focusSong.title,15,PINK,600),()->{focusSong=null;radio();}),-1,36);
        LinearLayout h=add(body,box(true),-1,46);add(h,text(wide?"New artists":"Your discovery mix",22,WHITE,700),0,-1);
        List<Song> visible=new ArrayList<>();
        for(Song s:suggestions)if(!db.unwelcome(s)&&visible.size()<15)visible.add(s);
        if(loading&&visible.isEmpty())empty(body,"Finding songs…","",null);
        else if(visible.isEmpty())empty(body,error.isEmpty()?"Heart a search result or add a song to a playlist to shape your mix.":error,"Find music",()->showTab(3));
        else{
            add(h,tintButton(tap(label("⊕ Save mix",14,PINK),()->editName(null,visible)),0),96,46);
            String hint=continuous()?"Keep scrolling, or just keep listening. Saving keeps the first 15.":
                "Choose More like this in ••• to tune your next picks.";
            TextView desc=add(body,text(hint,15,GREY,400),-1,-2,0,1,0,10);
            desc.setSingleLine(false);
            actions(body,suggestions.stream().filter(s->!db.unwelcome(s)).collect(java.util.stream.Collectors.toList()));
        }
    }
    void chip(LinearLayout l,String n,String id){
        TextView t=add(l,tap(label(n,14,WHITE),()->{focus=id;focusSong=null;radio();}),-2,39,0,0,8,0);
        pad(t,16,0);t.setBackground(shape(focus.equals(id)?PINK:SOFT,dp(22),0));
    }
    Song focusSong;
    int station;
    DiscoveryList feed;
    final List<Song> reserve=new ArrayList<>();
    final Set<String> usedSeeds=new HashSet<>();
    String pageError="";
    boolean continuous(){return db.prefs.getBoolean("continuousDiscovery",true);}
    void radio(){fetchRadio(false);}
    void moreRadio(){
        if(!loading&&tab==1&&!expanded&&!suggestions.isEmpty())fetchRadio(true);
    }
    void fetchRadio(boolean append){
        pageError="";db.weigh();
        if(!append){reserve.clear();usedSeeds.clear();}
        if(append&&!reserve.isEmpty()){
            reserve.removeIf(s->db.unwelcome(s)||db.hearts.contains(s)||db.recent.contains(s));
            if(!reserve.isEmpty()){
                appendRadio(new ArrayList<>(reserve),Collections.emptyList(),true);
                return;
            }
        }
        List<Song> known=new ArrayList<>(db.recent),seeds=new ArrayList<>(),likes=new ArrayList<>(),extra=new ArrayList<>();
        known.addAll(db.hearts);known.addAll(db.files);
        if(focus.isEmpty()||focus.equals("hearts"))for(Song s:db.hearts)if(s.music())likes.add(s);
        Collections.shuffle(likes);seeds.addAll(likes.subList(0,Math.min(2,likes.size())));
        List<Mix> lists=new ArrayList<>(db.mixes);Collections.shuffle(lists);
        for(Mix m:lists){
            known.addAll(m.songs);if(!focus.isEmpty()&&!m.id.equals(focus))continue;
            List<Song> group=new ArrayList<>();for(Song s:m.songs)if(s.music()&&!m.picks.contains(s.key))group.add(s);
            Collections.shuffle(group);if(!group.isEmpty())seeds.add(group.get(0));extra.addAll(group);
        }
        seeds.addAll(likes);seeds.addAll(extra);
        DiscoveryTaste taste=new DiscoveryTaste(db);
        if(focusSong!=null)taste.focus=focusSong.key;
        Map<String,Double> scores=new HashMap<>();
        for(Song seed:seeds)scores.put(seed.key,taste.seedScore(seed)+Math.random());
        seeds.sort(Comparator.comparingDouble((Song item)->scores.get(item.key)).reversed());
        if(!likes.isEmpty()&&!extra.isEmpty()){
            Song first=seeds.stream().filter(likes::contains).findFirst().orElse(null);
            Song second=seeds.stream().filter(s->!likes.contains(s)).findFirst().orElse(null);
            if(second!=null)seeds.add(0,second);
            if(first!=null)seeds.add(0,first);
        }
        if(focusSong!=null)seeds.add(0,focusSong);
        Set<String> seen=new HashSet<>();List<Song> chosen=new ArrayList<>();
        for(Song s:seeds)if(seen.add(Catalog.clean(s.artist))&&chosen.size()<6)chosen.add(s);
        List<Song> history=append?new ArrayList<>(suggestions):Collections.emptyList();
        if(append) {
            List<Song> links=new ArrayList<>();
            for(Song s:history.subList(Math.max(0,history.size()-60),history.size())){
                if(usedSeeds.contains(s.key)||db.unwelcome(s))continue;
                scores.put(s.key,taste.seedScore(s)+Math.random()*.6);
                links.add(s);
            }
            links.sort(Comparator.comparingDouble((Song s)->scores.get(s.key)).reversed());
            chosen.addAll(Math.min(3,chosen.size()),links);
            seen.clear();
            chosen.removeIf(s->!seen.add(Catalog.clean(s.artist)));
            if(chosen.size()>6)chosen.subList(6,chosen.size()).clear();
        }
        int id=++station;
        loading=!chosen.isEmpty();
        List<Song> previous=new ArrayList<>(suggestions.subList(Math.max(0,suggestions.size()-30),suggestions.size()));
        if(append){
            if(!loading)pageError="Choose a mix to find more songs.";
            if(feed!=null)feed.updateFooter();
        }else{
            error="";
            suggestions=new ArrayList<>();
            render(true);
        }
        if(!loading){answer(List.of());return;}
        Set<String> hidden=new HashSet<>(db.hidden);boolean wider=wide;
        new Thread(()->{
            List<Song> group=new ArrayList<>();String reason="";
            try{
                taste.history=history;
                group=Catalog.discover(taste,chosen,known,hidden,wider,previous);
                if(group.isEmpty())reason="No fresh matches right now. Try a different mix or refresh.";
            }catch(Exception e){reason="Can’t reach the music catalogue. Check your connection.";}
            List<Song> result=group;String message=reason;
            runOnUiThread(()->{
                if(id!=station)return;
                loading=false;
                if(result.isEmpty()){
                    if(append){pageError=message;if(feed!=null)feed.updateFooter();}
                    else{error=message;if(tab==1)render(true);}
                    answer(List.of());
                }else appendRadio(result,chosen,append);
            });
        },"Radio").start();
    }

    void appendRadio(List<Song> result,List<Song> sources,boolean append){
        for(Song song:sources)usedSeeds.add(song.key);
        reserve.clear();
        List<Song> batch=new ArrayList<>();
        for(Song s:result){
            if(db.unwelcome(s)||db.hearts.contains(s))continue;
            if(batch.size()<15)batch.add(s);else reserve.add(s);
        }
        if(batch.isEmpty())pageError="No fresh matches right now. Try another mix.";
        else new DiscoveryTaste(db).presented(batch,sources);
        suggestions.addAll(batch);
        answer(batch);
        if(tab!=1||isDestroyed())return;
        if(append&&feed!=null)feed.append(batch);
        else render(true);
    }
    void listMenu(){
        List<String> names=new ArrayList<>();names.add("＋ New playlist");
        List<Mix> lists=new ArrayList<>(db.mixes);for(Mix m:lists)names.add(m.name);
        for(Store.Mate mate:db.house)for(Mix m:mate.lists){lists.add(m);names.add(m.name+"  ·  "+mate.name);}
        menu("Playlists",names,i->{if(i==0)editName(null,List.of());else{detail=lists.get(i-1);render(true);}});
    }
    void playlist(){
        Mix m=detail;boolean own=m.own();
        LinearLayout line=add(body,box(true),-1,50);
        add(line,circle("Back",R.drawable.ic_chevron_left,false,this::back),43,43);
        add(line,new Space(this),0,1);
        if(own){
            add(line,circle("Add songs",R.drawable.ic_plus,false,()->addSongs(m)),43,43);gap(line,10);
            add(line,circle("Playlist options",R.drawable.ic_ellipsis,false,()->options(m)),43,43);
        }
        gear(line);
        LinearLayout cover=add(body,box(false),-1,-2);cover.setGravity(Gravity.CENTER_HORIZONTAL);
        int shelved=db.made.indexOf(m);
        add(cover,shelved<0?mosaic(m,184):record(faces().get(shelved)),shelved<0?184:200,shelved<0?184:200,0,6,0,15);
        TextView name=add(cover,label(m.name,27,WHITE),-1,-2);name.setSingleLine(false);name.setMaxLines(3);
        String about=m instanceof Store.Theirs?(m.detail.isEmpty()?"":m.detail+"\n")+"From "+((Store.Theirs)m).by:m.detail;
        if(!about.isEmpty()){TextView t=add(cover,label(about,14,PALE),-1,-2,7,5,7,5);t.setSingleLine(false);}
        add(cover,label(summary(m),13,PALE),-1,27);gap(body,11);
        if(db.online&&!m.songs.isEmpty()&&m.songs.size()<=100)
            add(body,tintButton(tap(label("＋  Add playlist to home queue",15,PINK),()->speakers.add(m.songs,false)),1),-1,40,18,0,18,0);
        if(!m.songs.isEmpty())actions(body,m.songs);
        if(!own){
            LinearLayout more=add(body,box(true),-1,44,0,0,0,10);
            for(int i=0;i<(m instanceof Store.Made?2:1);i++){
                boolean again=i==1;
                TextView t=add(more,tap(label(!again?"Keep":player.making?"Finding songs…":"New songs",15,PINK),()->{if(again)Maker.make(player,m.id);else keep(m);}),0,44);
                t.setBackground(shape(SOFT,dp(22),0));t.setEnabled(!again||!player.making);
                if(!again&&m instanceof Store.Made)gap(more,12);
            }
        }
        if(!m.picks.isEmpty()){
            LinearLayout strip=add(body,box(true),-1,43);
            add(strip,text("✦  "+m.picks.size()+" discoveries",14,WHITE,500),0,-1);
            add(strip,tap(label("Play discoveries",14,PINK),()->{List<Song> picks=new ArrayList<>();for(Song s:m.songs)if(m.picks.contains(s.key))picks.add(s);if(!picks.isEmpty())play(picks,0);}),-2,-1);
        }
        songs(body,m.songs,false);
        if(own){add(body,tap(label("⊕  Add songs",17,PINK),()->addSongs(m)),-1,56);goesWell(m);}
    }
    /** A made playlist looks like one large record in the app's own colours. Its name stands below, where nothing disturbs it. */
    View record(Song face){
        FrameLayout f=new FrameLayout(this);f.addView(cover(face,16),new FrameLayout.LayoutParams(-1,-1));
        android.graphics.drawable.GradientDrawable shade=new android.graphics.drawable.GradientDrawable(android.graphics.drawable.GradientDrawable.Orientation.TL_BR,new int[]{0x4dff5f50,0x42c0148f});
        shade.setCornerRadius(dp(16));View layer=new View(this);layer.setBackground(shade);f.addView(layer,new FrameLayout.LayoutParams(-1,-1));
        return f;
    }
    /** The picture of each made playlist, all of them different */
    List<Song> faces(){
        List<List<Song>> all=new ArrayList<>();for(Store.Made m:db.made)all.add(m.songs);
        return Mixes.covers(all,s->s.art.isEmpty()?s.key:s.art);
    }
    void keep(Mix made){
        Mix list=new Mix(made.name);list.songs.addAll(made.songs);save(list);
        alerts.show("Kept as a playlist",list.name,list.songs.isEmpty()?null:list.songs.get(0),R.drawable.ic_check,null,null);
    }

    // Goes well with this
    static final class Well{final List<Song> pool=new ArrayList<>();boolean loading,asked;}
    final Map<String,Well> wells=new HashMap<>();
    void goesWell(Mix m){
        if(m.songs.isEmpty())return;
        Well well=wells.computeIfAbsent(m.id,k->new Well());
        Set<String> out=new HashSet<>(db.hidden);for(Song s:m.songs)out.add(s.key);
        List<Song> five=Mixes.pick(well.pool,out,5);
        if(five.isEmpty()&&!well.asked)findMore(m,well);
        add(body,text("Goes well with this",21,WHITE,700),-1,40,0,10,0,0);
        for(Song s:five){
            Runnable take=()->{if(!m.songs.contains(s)){m.songs.add(s);save(m);render(false);}};
            LinearLayout row=add(body,tap(box(true),take),-1,66);
            add(row,cover(s,10),50,50);gap(row,13);
            LinearLayout words=add(row,box(false),0,-2);
            add(words,text(s.title,16.5f,WHITE,530),-1,23);add(words,text(s.artist,14,GREY,400),-1,21);
            add(row,button("Add "+s.title,R.drawable.ic_plus,PINK,11,take),44,44);
        }
        if(well.loading)empty(body,"Finding songs…","",null);
        else add(body,tap(label("Others",15,PINK),()->{well.pool.removeAll(five);if(Mixes.pick(well.pool,out,1).isEmpty())well.asked=false;render(false);}),-1,48);
    }
    /** Stations of three of its songs, picked at random */
    void findMore(Mix m,Well well){
        List<Song> seeds=new ArrayList<>(m.songs);seeds.removeIf(s->s.podcast);Collections.shuffle(seeds);
        if(seeds.isEmpty()){well.asked=true;return;}
        List<Song> three=new ArrayList<>(seeds.subList(0,Math.min(3,seeds.size())));
        well.asked=well.loading=true;well.pool.clear();
        DiscoveryTaste taste=new DiscoveryTaste(db);Set<String> hidden=new HashSet<>(db.hidden);
        List<Song> known=new ArrayList<>(db.hearts);known.addAll(db.files);known.addAll(m.songs);
        Store.io.execute(()->{
            List<Song> found=taste.ordered(three,Maker.stations(three),known,hidden);
            runOnUiThread(()->{well.loading=false;well.pool.addAll(found);if(detail==m&&!expanded&&!isDestroyed())render(false);});
        });
    }
    void save(Mix m){db.edit(m,false);sync(false);}
    void addSongs(Mix m){picking=m;showTab(3);}
    void editName(Mix m,List<Song> initial){
        if(m==null){new NewPlaylist(this,initial);return;}
        LinearLayout fields=box(false);pad(fields,22,10);
        EditText name=add(fields,new EditText(this),-1,-2);name.setSingleLine();name.setHint("Playlist name");name.setFilters(new InputFilter[]{new InputFilter.LengthFilter(80)});
        EditText description=add(fields,new EditText(this),-1,-2);description.setHint("Description");description.setFilters(new InputFilter[]{new InputFilter.LengthFilter(280)});
        name.setText(m.name);description.setText(m.detail);
        new AlertDialog.Builder(this).setTitle("Edit playlist").setView(fields).setNegativeButton("Cancel",null)
            .setPositiveButton("Save",(d,k)->{
                String n=name.getText().toString().trim();if(n.isEmpty()){toast("Enter a name");return;}
                m.name=n;m.detail=description.getText().toString();save(m);
                toast("Playlist saved");render(false);
            }).show();
    }
    void options(Mix m){
        menu(m.name,i->{
            if(i==0)addSongs(m);else if(i==1)editName(m,List.of());
            else new AlertDialog.Builder(this).setMessage("Delete this playlist? Audio files will stay in your library.").setNegativeButton("Cancel",null)
                .setPositiveButton("Delete",(d,k)->{db.edit(m,true);sync(false);detail=null;render(true);}).show();
        },"Add songs","Edit playlist","Delete playlist");
    }
    void download(Song song){
        Song s=db.live(song);Store.serial.execute(()->{
            try{db.home("download",null,s);runOnUiThread(()->{toast("Saved on this phone");render(false);});}
            catch(Exception e){runOnUiThread(()->toast("Connect to your home server to save this song"));}
        });
    }
    void addTo(Song s){
        List<String> names=new ArrayList<>();names.add("＋ New playlist");List<Mix> lists=new ArrayList<>(db.mixes);
        for(Mix m:lists)names.add((m.songs.contains(s)?"✓  ":"")+m.name);
        menu("Add to Playlist",names,i->{
            if(i==0){editName(null,List.of(s));return;}
            Mix m=lists.get(i-1);if(m.songs.contains(s))return;m.songs.add(s);save(m);toast("Added to "+m.name);render(false);
        });
    }
    void songMenu(Song s){
        List<String> a=new ArrayList<>();a.add("Add to Playlist");
        if(player.song!=null&&!player.remote){a.add("Play next");a.add("Add to end");}
        if(db.online&&(s.online()||!db.live(s).remote.isEmpty())){a.add("Add to home queue");a.add("Play next at home");}
        if(!s.online()&&!db.file(s).exists())a.add("Save on this phone");
        if(tab==1&&!expanded)a.add("More like this");
        String never="Never suggest "+s.artist;
        if(!s.podcast){
            a.add(db.dislikes.contains(s.key)?"Allow this song again":"Dislike");
            if(!Dislikes.who(s.artist).isEmpty()&&!db.dislikes.artists.containsKey(Dislikes.who(s.artist)))a.add(never);
        }
        if(detail!=null&&detail.own()&&detail.songs.contains(s)&&!expanded){a.add("Move up");a.add("Move down");a.add("Remove from playlist");}
        if(expanded){a.add("Find a line");a.add("Import timed lyrics");a.add("Sleep timer");a.add("Stop playback");}
        menu(s.title,a,i->{
            String item=a.get(i);
            if(item.equals(never)){turnOff(s);return;}
            switch(item){
                case "Add to Playlist":addTo(s);break;
                case "Play next":player.queue.add(player.index+1,s);toast("Playing next");break;
                case "Add to end":player.add(s);if(player.tv==null||s.online())toast("Added to queue");break;
                case "Add to home queue":speakers.enqueue(s);break;
                case "Play next at home":speakers.add(List.of(s),true);break;
                case "Save on this phone":download(s);break;
                case "More like this":DiscoveryTaste.learn(db,s,DiscoveryTaste.Signal.MORE);focusSong=s;radio();break;
                case "Dislike":dislike(s);break;
                case "Allow this song again":allow(s);break;
                case "Find a line":panel.findLine();break;
                case "Import timed lyrics":choose(12);break;
                case "Sleep timer":panel.sleep();break;
                case "Stop playback":if(player.remote)speakers.send(Store.obj("action","stop"));player.stopMusic();break;
                default:
                    int k=detail.songs.indexOf(s);if(k<0)return;
                    if(item.startsWith("Remove")){detail.songs.remove(s);detail.picks.remove(s.key);}
                    else Collections.swap(detail.songs,k,Math.max(0,Math.min(detail.songs.size()-1,k+(item.endsWith("up")?-1:1))));
                    save(detail);render(false);
            }
        });
    }
    // ---- A home that is there
    /** What the button for joining shows: the homes, and the one being joined */
    String drawnHomes="";
    private String drawing(List<Nearby.Home> homes){return names(homes)+(player.joining==null?"":player.joining.id);}
    static String names(List<Nearby.Home> homes){StringBuilder b=new StringBuilder();for(Nearby.Home h:homes)b.append(h.id).append(h.name).append(h.open);return b.toString();}
    final Runnable offer=this::offerHome;
    /** Said once per start, and three times in all for each home */
    void offerHome(){
        if(player==null||player.offered||!visible||isDestroyed())return;
        ViewGroup content=findViewById(android.R.id.content);
        for(int i=0;i<content.getChildCount();i++)if(content.getChildAt(i) instanceof Opening){
            handler.removeCallbacks(offer);handler.postDelayed(offer,700);return;
        }
        for(Nearby.Home home:player.near()){
            if(player.forgotten.contains(home.id))continue;
            String key="offered-"+home.id;int times=db.prefs.getInt(key,0);if(times>=3)continue;
            player.offered=true;db.prefs.edit().putInt(key,times+1).apply();
            alerts.show(home.name+" is here","Join its music and speakers",null,R.drawable.ic_speaker,"Join",()->join(home));
            return;
        }
    }
    void homesChanged(){
        offerHome();
        if(settingsPanel!=null)settingsPanel.nearby();
        if(tab==0&&detail==null&&!expanded&&!findLibrary&&!drawnHomes.equals(drawing(player.near())))render(false);
    }
    /** The home asks for its code, this once */
    void askHomeCode(Nearby.Home home,String wrong){
        if(isFinishing()||isDestroyed())return;
        LinearLayout box=box(false);pad(box,22,4);
        EditText field=add(box,new EditText(this),-1,52);field.setHint("Code");field.setSingleLine();field.setTextSize(17);
        field.setInputType(InputType.TYPE_CLASS_TEXT|InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS|InputType.TYPE_TEXT_VARIATION_VISIBLE_PASSWORD);
        field.setFilters(new InputFilter[]{new InputFilter.LengthFilter(64)});field.setImeOptions(android.view.inputmethod.EditorInfo.IME_ACTION_GO);
        AlertDialog dialog=new AlertDialog.Builder(this).setTitle(home.name+" asks for its code").setMessage(wrong==null?"Only this once. Whoever set up this home knows it.":wrong)
            .setView(box).setNegativeButton("Cancel",null).setPositiveButton("Join",(d,which)->player.join(home,field.getText().toString())).create();
        field.setOnEditorActionListener((v,action,event)->{dialog.getButton(AlertDialog.BUTTON_POSITIVE).performClick();return true;});
        dialog.getWindow().setSoftInputMode(android.view.WindowManager.LayoutParams.SOFT_INPUT_STATE_VISIBLE);
        dialog.show();field.requestFocus();
    }
    void join(Nearby.Home home){
        if(home.open){player.join(home,null);if(tab==0&&detail==null&&!expanded)render(false);return;}
        // It wants its setup code, which is typed in Settings.
        if(settingsPanel==null){SettingsPanel.shown=3;settings();}else settingsPanel.choose(3);
        settingsPanel.askCode();
    }
    void forgetHome(){
        speakers.forget();player.forgetHome();
        if(settingsPanel!=null)settingsPanel.fill();
        render(false);
    }
    void joined(boolean busy){
        alerts.show("Joined "+db.prefs.getString("homeName",Edition.HOME),busy?"Your music stays here":"Its music plays on its speakers",null,
            R.drawable.ic_speaker,busy?"Play there":"Play here",()->{player.room.select(busy?0:1);render(false);});
        if(settingsPanel!=null)settingsPanel.fill();
        if(!expanded)render(false);
        sync(false);
    }
    void tookHere(){
        alerts.show("Playing here now",db.prefs.getString("homeName",Edition.HOME)+" plays on",null,
            R.drawable.ic_smartphone,"Pause it there",()->player.control(Store.obj("action","stop")));
    }

    void stays(){
        alerts.show(db.prefs.getString("homeName",Edition.HOME)+" is here","Your music stays here",null,
            R.drawable.ic_speaker,"Play there",()->{player.room.select(0);render(false);});
    }
    /** Said when it happens, or on coming back to the app if the home is still away */
    void showLost(){
        if(player==null||player.lost==null||!visible)return;
        Playback.Lost from=player.lost;player.lost=null;
        if(db.online||player.playing)return;
        alerts.show(db.prefs.getString("homeName",Edition.HOME)+" is out of reach","The music can go on here",null,
            R.drawable.ic_smartphone,"Play here",()->{player.goOn(from);render(false);});
    }

    // ---- Made for you
    long began;
    /** When the Library is in view, and not while the app is still starting */
    void makeMixes(){if(player!=null&&visible&&SystemClock.elapsedRealtime()-began>=20000)Maker.make(player,null);}
    void madeChanged(){
        if(detail instanceof Store.Made){
            String id=detail.id;
            for(Store.Made m:db.made)if(m.id.equals(id))detail=m;
        }
        if(!expanded&&(detail instanceof Store.Made||tab==0&&detail==null&&!findLibrary))render(false);
    }
    void television(){SettingsPanel.shown=2;settings();}
    void route(){
        if(player.tv!=null){
            menu(player.tv.name,i->{if(i==0)player.leaveTV();else television();},"Disconnect","All TVs");
            return;
        }
        menu("Audio output",i->{
            if(i==5){television();return;}
            if(i==4){speakers.open();return;}
            if(i==3){startActivity(new Intent(android.provider.Settings.ACTION_BLUETOOTH_SETTINGS));return;}
            player.room.select(i);
            render(false);
        },"Automatic · "+player.homeName()+" when in reach","This phone",player.homeName(),"Bluetooth devices","Shared queue and volume","Play on a TV…");
    }
    void settings(){
        if(settingsPanel==null){
            settingsPanel=new SettingsPanel(this);
            root.addView(settingsPanel,new FrameLayout.LayoutParams(-1,-1));
        }
    }
    void toast(String msg){
        if(!visible||alerts==null)return;
        boolean problem=msg.toLowerCase(Locale.ROOT).matches(".*(unavailable|failed|couldn.t|check|error|offline|disconnected).*");
        if(msg.startsWith("Connected"))alerts.show("Connected","Home server",null,R.drawable.ic_check,null,null);
        else if(problem&&msg.toLowerCase(Locale.ROOT).matches(".*(server|connection|home|speaker).*"))
            alerts.show("Couldn’t connect","Check the address and pairing",null,R.drawable.ic_network,"Retry",()->sync(true));
        else alerts.show(msg,"",null,problem?R.drawable.ic_network:R.drawable.ic_check,null,null);
    }
    Song lyricTarget;
    void choose(int code){
        lyricTarget=player.song;
        startActivityForResult(new Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE)
            .setType(code==11?"audio/*":"*/*").putExtra(Intent.EXTRA_ALLOW_MULTIPLE,code==11),code);
    }
    public void onActivityResult(int code,int result,Intent data){
        super.onActivityResult(code,result,data);if(result!=RESULT_OK||data==null||db==null)return;
        List<Uri> uris=new ArrayList<>();
        if(data.getClipData()!=null)for(int i=0;i<data.getClipData().getItemCount();i++)uris.add(data.getClipData().getItemAt(i).getUri());
        else uris.add(data.getData());
        Song target=lyricTarget;
        Store.serial.execute(()->{
            for(Uri u:uris)try{
                if(code==12&&target!=null){
                    String input=Store.text(getContentResolver().openInputStream(u));
                    if(Lyrics.parse(input,target.seconds)==null)throw new IOException("No timed lyrics found");
                    try(FileOutputStream out=openFileOutput(target.key+".lrc",0)){out.write(input.getBytes("UTF-8"));}
                    runOnUiThread(()->{if(player.song==target)player.loadLyrics();});
                }else{
                    Song s=db.importFile(u);
                    runOnUiThread(()->{if(!db.files.contains(s))db.files.add(0,s);db.save();render(false);sync(false);});
                }
            }catch(Exception e){runOnUiThread(()->toast("Import failed · "+e.getMessage()));}
        });
    }
    Panel leaving;
    void openPlayer(){
        if(expanded||player.song==null)return;
        if(leaving!=null){leaving.animate().cancel();root.removeView(leaving);leaving=null;}
        getSystemService(android.view.inputmethod.InputMethodManager.class).hideSoftInputFromWindow(root.getWindowToken(),0);
        expanded=true;panel=new Panel(this);root.addView(panel);panel.setTranslationY(dp(sh));panel.animate().translationY(0).setDuration(280).setInterpolator(Design.SHEET).start();
    }
    void closePlayer(){
        Panel old=panel;if(old==null)return;expanded=false;panel=null;
        if(dirtyUI){dirtyUI=false;render(false);}
        if(feed!=null)feed.maybeLoad();
        leaving=old;old.setClickable(false);
        old.animate().translationY(dp(sh)).setDuration(280).setInterpolator(Design.SHEET)
            .withEndAction(()->{root.removeView(old);if(leaving==old)leaving=null;}).start();
    }
}
