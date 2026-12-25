package io.github.lucaperullo.musyca;

import android.content.*;
import android.net.Uri;
import android.media.MediaMetadataRetriever;
import android.security.keystore.*;
import android.util.Base64;
import org.json.*;
import java.util.*;
import java.util.concurrent.*;
import java.security.*;
import java.io.*;
import java.net.*;
import java.nio.charset.StandardCharsets;
import javax.net.ssl.*;
import javax.crypto.*;
import javax.crypto.spec.GCMParameterSpec;

class Song implements Mixes.Tune {
    Song seed;
    boolean fresh;
    String key,title,artist,ext,art="",video="",remote="",length="",reason="";
    double seconds;
    boolean pending,podcast;
    Song(String key,String title,String artist,String ext,double seconds){
        this.key=key;this.title=title;this.artist=artist;this.ext=ext;this.seconds=seconds;
    }
    Song(JSONObject o){
        this(o.optString("key"),o.optString("title"),o.optString("artist"),o.optString("ext"),o.optDouble("seconds",0));
        remote=o.optString("remote");pending=o.optBoolean("pending");
        JSONObject v=o.optJSONObject("video");
        if(v!=null){video=v.optString("id");art=v.optString("art");length=v.optString("length");podcast=v.optBoolean("podcast");}
        if(!key.matches("[A-Za-z0-9_-]{1,96}")||!ext.matches("[A-Za-z0-9]{1,12}")||
          (online()&&(!video.matches("[A-Za-z0-9_-]{11}")||!key.equals("yt-"+video))))throw new IllegalArgumentException("Invalid song");
    }
    boolean online(){return !video.isEmpty();}
    public String key(){return key;}
    public String artist(){return artist;}
    public String title(){return title;}
    public double seconds(){return seconds;}
    /** Something Discover can learn from */
    boolean music(){return online()&&!podcast;}
    JSONObject json(){
        JSONObject o=Store.obj("key",key,"title",title,"artist",artist,"seconds",seconds,"ext",ext);
        if(online())Store.put(o,"video",Store.obj("id",video,"title",title,"artist",artist,"art",art,"length",length));
        if(podcast)Store.put(o.optJSONObject("video"),"podcast",true);
        if(!remote.isEmpty())Store.put(o,"remote",remote);
        if(pending)Store.put(o,"pending",true);
        return o;
    }
    public boolean equals(Object o){return o instanceof Song && ((Song)o).key.equals(key);}
    public int hashCode(){return key.hashCode();}
    static ArrayList<Song> read(JSONArray a)throws Exception {
        ArrayList<Song> list=new ArrayList<>();
        if(a!=null)for(int i=0;i<a.length();i++)list.add(new Song(a.getJSONObject(i)));
        return list;
    }
    static JSONArray array(List<Song> list){JSONArray a=new JSONArray(); for(Song s:list)a.put(s.json());return a;}
}
class Mix {
    String id=UUID.randomUUID().toString().toUpperCase(Locale.ROOT), name,detail="";
    ArrayList<Song> songs=new ArrayList<>();Set<String> picks=new HashSet<>();
    Mix(String n){name=n;}
    Mix(JSONObject o)throws Exception{
        name=o.getString("name");id=UUID.fromString(o.getString("id")).toString().toUpperCase(Locale.ROOT);
        detail=o.optString("detail");songs=Song.read(o.getJSONArray("tracks"));JSONArray a=o.optJSONArray("picks");
        if(a!=null)for(int i=0;i<a.length();i++)picks.add(a.getString(i));
    }
    /** This person's own, to be changed. The others can be played and kept. */
    boolean own(){return true;}
    JSONObject json(){return Store.obj("name",name,"detail",detail,"id",id,"tracks",Song.array(songs),"picks",new JSONArray(picks));}
    static List<Mix> read(JSONArray a)throws Exception{List<Mix> r=new ArrayList<>();for(int i=0;i<a.length();i++)r.add(new Mix(a.getJSONObject(i)));return r;}
}
class Store {
    static final ExecutorService io=Executors.newFixedThreadPool(4), serial=Executors.newSingleThreadExecutor();
    /** Only for writing down what was played, so that no download holds it up */
    private static final ExecutorService notes=Executors.newSingleThreadExecutor();
    /** One song that was heard. It carries the song itself only when the library doesn't have it. */
    static final class Played{
        final String key;final long at;final boolean done;final Song song;
        Played(String key,long at,boolean done,Song song){this.key=key;this.at=at;this.done=done;this.song=song;}
    }
    /** A playlist made for the listener; `detail` says why */
    static final class Made extends Mix{
        long made;
        Made(String id,String name,String why,long made,List<Song> list){super(name);this.id=id;detail=why;this.made=made;songs.addAll(list);}
        boolean own(){return false;}
    }
    /** A playlist or mix of someone else at home */
    static final class Theirs extends Mix{
        final String by;
        Theirs(JSONObject o,String by)throws Exception{super(o);this.by=by;}
        boolean own(){return false;}
    }
    /** Someone else at home, with everything they show */
    static final class Mate{
        final String name;final List<Theirs> lists=new ArrayList<>();
        Mate(String name){this.name=name;}
    }
    final List<Mate> house=new ArrayList<>();
    /** Which state of the others' playlists this is; the home sends them only when it is another one */
    String houseVersion="";
    private final SharedPreferences others;
    private void readHouse(JSONObject o)throws Exception{
        List<Mate> all=new ArrayList<>();JSONArray members=o.optJSONArray("members");
        if(members!=null)for(int i=0;i<members.length();i++){
            JSONObject m=members.getJSONObject(i);Mate mate=new Mate(m.getString("name"));
            for(String kind:new String[]{"lists","mixes"}){
                JSONArray a=m.optJSONArray(kind);
                if(a!=null)for(int k=0;k<a.length();k++)mate.lists.add(new Theirs(a.getJSONObject(k),mate.name));
            }
            all.add(mate);
        }
        house.clear();house.addAll(all);houseVersion=o.optString("version");
    }
    /** What the home said about the others: null from an older home, only the version when nothing is new. Says whether anything changed. */
    boolean keepHouse(JSONObject o){
        if(o!=null&&!o.has("members")&&o.optString("version").equals(houseVersion))return false;
        if(o==null&&house.isEmpty())return false;
        try{readHouse(o==null?new JSONObject():o);others.edit().putString("house",o==null?"{}":o.toString()).apply();}
        catch(Exception damaged){android.util.Log.w("Home","The others’ playlists couldn’t be read");return false;}
        return true;
    }
    Theirs theirs(String id){for(Mate m:house)for(Theirs t:m.lists)if(t.id.equals(id))return t;return null;}
    /** What the others see of this device: its name and the playlists made on it. Null: nothing. */
    JSONObject about(){
        if(!prefs.getBoolean("sharePlaylists",true))return null;
        JSONArray a=new JSONArray();
        if(!hearts.isEmpty()||!plays.isEmpty())for(Made m:made)if(!m.songs.isEmpty()&&a.length()<12){
            // The home wants an id of its own kind, always the same for the same mix.
            JSONObject o=m.json();put(o,"id",UUID.nameUUIDFromBytes((device()+m.id).getBytes(StandardCharsets.UTF_8)).toString().toUpperCase(Locale.ROOT));
            put(o,"name",m.name.substring(0,Math.min(80,m.name.length())));put(o,"detail",m.detail.substring(0,Math.min(280,m.detail.length())));a.put(o);
        }
        return obj("name",deviceName(),"mixes",a);
    }
    String deviceName(){
        String name=android.provider.Settings.Global.getString(ctx.getContentResolver(),"device_name");
        if(name==null||name.trim().isEmpty())name=android.os.Build.MODEL;
        return name.substring(0,Math.min(48,name.length()));
    }
    final List<Played> plays=new ArrayList<>();
    final List<Made> made=new ArrayList<>();
    private final SharedPreferences history,unwanted;
    /** What this person doesn't want to hear */
    volatile Dislikes dislikes=new Dislikes();
    /** Whether a song is one of these, worked out once per song */
    private final Map<String,Boolean> verdicts=new HashMap<>();
    final Context ctx;
    final SharedPreferences prefs;
    final List<Song> files=new ArrayList<>(), hearts=new ArrayList<>(), recent=new ArrayList<>();
    final List<Mix> mixes=new ArrayList<>();
    final Set<String> hidden=new HashSet<>(),dirty=new HashSet<>(),deleted=new HashSet<>();
    final String listener;
    int version;
    static final String PREFS="home";
    boolean syncing,online;
    volatile String host;
    final HomeRoute route=new HomeRoute();
    static JSONObject obj(Object... a){JSONObject o=new JSONObject();for(int i=0;i<a.length;i+=2)put(o,(String)a[i],a[i+1]);return o;}
    static void put(JSONObject o,String k,Object v){try{o.put(k,v);}catch(Exception e){throw new IllegalArgumentException(e);}}
    Store(Context c){
        ctx=c;prefs=c.getSharedPreferences(PREFS,0);history=c.getSharedPreferences("plays",0);unwanted=c.getSharedPreferences("dislikes",0);others=c.getSharedPreferences("house",0);
        host=prefs.getString("host",HomeRoute.NAME);
        listener=prefs.getString("listener",(UUID.randomUUID().toString()+UUID.randomUUID()).replace("-",""));
        prefs.edit().putString("listener",listener).apply();
        try{
            files.addAll(Song.read(new JSONArray(prefs.getString("files","[]"))));
            hearts.addAll(Song.read(new JSONArray(prefs.getString("hearts","[]"))));
            recent.addAll(Song.read(new JSONArray(prefs.getString("recent","[]"))));
            mixes.addAll(Mix.read(new JSONArray(prefs.getString("lists","[]"))));
            for(String k:new String[]{"dirty","deleted","hidden"})(k.equals("dirty")?dirty:k.equals("deleted")?deleted:hidden).addAll(prefs.getStringSet(k,Collections.emptySet()));
        }catch(Exception e){throw new IllegalStateException("Music storage error",e);}
        readPlays();readMade();readDislikes();
        try{readHouse(new JSONObject(others.getString("house","{}")));}catch(Exception damaged){android.util.Log.w("Home","The others’ playlists couldn’t be read");}
    }
    private void readPlays(){
        String saved=history.getString("list",null);
        if(saved==null){
            // The first start with a history: what was played lately counts, an hour apart.
            long now=System.currentTimeMillis()/1000;
            for(Song s:recent)if(!s.podcast)plays.add(new Played(s.key,now-3600L*(plays.size()+1),true,s));
            savePlays();return;
        }
        try{
            JSONArray all=new JSONArray(saved);
            for(int i=0;i<all.length();i++){
                JSONObject o=all.getJSONObject(i),song=o.optJSONObject("song");
                plays.add(new Played(o.getString("key"),o.getLong("at"),o.optBoolean("done"),song==null?null:new Song(song)));
            }
        }catch(Exception damaged){android.util.Log.w("Plays","Listening history couldn’t be read");}
    }
    /** A song ended or was left after `heard` of `length` milliseconds */
    void played(Song s,long heard,long length){
        if(s.podcast||!Mixes.counts(heard,length))return;
        plays.add(0,new Played(s.key,System.currentTimeMillis()/1000,Mixes.done(heard,length),s));
        while(plays.size()>Mixes.KEPT)plays.remove(plays.size()-1);
        savePlays();
    }
    void forgetPlays(){plays.clear();savePlays();}
    private void savePlays(){
        List<Played> all=new ArrayList<>(plays);Set<String> library=new HashSet<>();for(Song s:files)library.add(s.key);
        notes.execute(()->{
            JSONArray a=new JSONArray();
            for(Played p:all){
                JSONObject o=obj("key",p.key,"at",p.at,"done",p.done);
                if(p.song!=null&&!library.contains(p.key))put(o,"song",p.song.json());
                a.put(o);
            }
            history.edit().putString("list",a.toString()).apply();
        });
    }
    /** A song of the library by its key */
    Song song(String key){for(Song s:files)if(s.key.equals(key))return s;return null;}
    private static List<String> strings(JSONArray a){List<String> out=new ArrayList<>();if(a!=null)for(int i=0;i<a.length();i++)out.add(a.optString(i));return out;}
    private void readDislikes(){
        try{
            JSONObject o=new JSONObject(unwanted.getString("list","{}")),off=o.optJSONObject("artists");
            List<Dislikes.Entry> songs=new ArrayList<>();List<Dislikes.Skip> skips=new ArrayList<>();Map<String,String> artists=new LinkedHashMap<>();
            JSONArray a=o.optJSONArray("songs"),b=o.optJSONArray("skips");
            if(a!=null)for(int i=0;i<a.length();i++){
                JSONObject s=a.getJSONObject(i);
                songs.add(new Dislikes.Entry(s.getString("key"),s.optString("title"),s.optString("artist"),strings(s.optJSONArray("kin")),strings(s.optJSONArray("kinArtists"))));
            }
            if(b!=null)for(int i=0;i<b.length();i++){JSONObject s=b.getJSONObject(i);skips.add(new Dislikes.Skip(s.getString("key"),s.optString("by"),s.getLong("at")));}
            if(off!=null)for(Iterator<String> it=off.keys();it.hasNext();){String k=it.next();artists.put(k,off.getString(k));}
            dislikes=new Dislikes(songs,skips,artists,Map.of());
        }catch(Exception damaged){android.util.Log.w("Dislikes","The dislikes couldn’t be read");}
    }
    void dislikes(Dislikes next){
        dislikes=next;verdicts.clear();
        notes.execute(()->{
            JSONArray songs=new JSONArray(),skips=new JSONArray();
            for(Dislikes.Entry e:next.songs)songs.put(obj("key",e.key,"title",e.title,"artist",e.artist,"kin",new JSONArray(e.kin),"kinArtists",new JSONArray(e.kinArtists)));
            for(Dislikes.Skip x:next.skips)skips.put(obj("key",x.key,"by",x.by,"at",x.at));
            unwanted.edit().putString("list",obj("songs",songs,"skips",skips,"artists",new JSONObject(next.artists)).toString()).apply();
        });
    }
    /** Sets what this person likes against the dislikes, as it is now */
    void weigh(){
        if(dislikes.empty()&&dislikes.skips.isEmpty())return;
        dislikes=dislikes.loving(Maker.book(this).love());verdicts.clear();
    }
    void skipped(Song s){if(!s.podcast)dislikes(dislikes.skipped(s,System.currentTimeMillis()/1000));}
    /** A song that never comes up by itself. A favourite may, unless this person disliked that very song. */
    boolean unwelcome(Song s){
        return hidden.contains(s.key)||dislikes.contains(s.key)||!hearts.contains(s)&&verdicts.computeIfAbsent(s.key,k->dislikes.never(s));
    }
    private void readMade(){
        try{
            JSONArray all=new JSONArray(prefs.getString("mixes","[]"));
            for(int i=0;i<all.length();i++){
                JSONObject o=all.getJSONObject(i);
                made.add(new Made(o.getString("id"),o.getString("name"),o.optString("why"),o.optLong("made"),Song.read(o.getJSONArray("tracks"))));
            }
        }catch(Exception damaged){made.clear();}
    }
    void saveMade(){
        JSONArray a=new JSONArray();
        for(Made m:made)a.put(obj("id",m.id,"name",m.name,"why",m.detail,"made",m.made,"tracks",Song.array(m.songs)));
        prefs.edit().putString("mixes",a.toString()).apply();
    }
    void save(){
        JSONArray a=new JSONArray();for(Mix m:mixes)a.put(m.json());
        prefs.edit().putString("lists",a.toString()).putString("hearts",Song.array(hearts).toString())
            .putString("files",Song.array(files).toString()).putString("recent",Song.array(recent).toString())
            .putStringSet("dirty",dirty).putStringSet("deleted",deleted).putStringSet("hidden",hidden).apply();
    }
    void edit(Mix m,boolean remove){
        if(remove){mixes.remove(m);deleted.add(m.id);dirty.remove(m.id);}
        else{if(!mixes.contains(m))mixes.add(0,m);dirty.add(m.id);deleted.remove(m.id);}
        version++;save();
    }
    /** Made once for this install: how a home knows this device again */
    String device(){
        String id=prefs.getString("device",null);
        if(id==null){byte[] random=new byte[16];new SecureRandom().nextBytes(random);id=hex(random);prefs.edit().putString("device",id).apply();}
        return id;
    }
    /** The id of the paired home's certificate, as it announces it */
    String pinnedId(){
        try{pinned();return Join.mark(leaf.getEncoded());}catch(Exception e){return "";}
    }
    /** The paired home was found at another address */
    synchronized void moved(String addr,int port){
        if(!custom()||!privateIP(addr))return;
        host=addr;prefs.edit().putString("host",addr).putInt("homePort",port).apply();
    }
    /** Counts the homes left behind, so that a late answer from one changes nothing */
    volatile int era;
    /** Address, key and certificate go. Songs that are only there leave the library; what is saved here stays. */
    synchronized void forgetHome(){
        era++;
        files.removeIf(s->!s.online()&&!s.remote.isEmpty()&&!file(s).exists());
        for(Song s:files)s.remote="";
        host=HomeRoute.NAME;tls=null;leaf=null;online=syncing=false;keepHouse(null);
        prefs.edit().remove("auth").remove("iv").remove("homeCertificate").remove("homePort").remove("homeName")
            .remove("localHostOnly").remove("host").apply();
        save();
    }
    File tripFile(Song s){return new File(ctx.getFilesDir(),s.key+".trip.m4a");}
    File file(Song s){
        File original=new File(ctx.getFilesDir(),s.key+"."+s.ext);
        File trip=tripFile(s);
        return !original.exists()&&trip.isFile()?trip:original;
    }
    Song live(Song s){int i=files.indexOf(s);return i<0?s:files.get(i);}
    boolean paired(){return prefs.contains("auth");}
    static SecretKey secret()throws Exception{
        KeyStore ks=KeyStore.getInstance("AndroidKeyStore");ks.load(null);
        String alias="Musyca";
        if(ks.containsAlias(alias))return (SecretKey)ks.getKey(alias,null);
        KeyGenerator g=KeyGenerator.getInstance("AES","AndroidKeyStore");
        g.init(new KeyGenParameterSpec.Builder(alias,KeyProperties.PURPOSE_ENCRYPT|KeyProperties.PURPOSE_DECRYPT)
            .setBlockModes("GCM").setEncryptionPaddings("NoPadding").build());
        return g.generateKey();
    }
    boolean custom(){return prefs.contains("homeCertificate");}
    boolean localHostOnly(){return true;}
    static boolean privateIP(String addr){
        String[] parts=addr.split("\\.",-1);
        if(parts.length!=4)return false;
        for(String s:parts)if(!s.matches("0|[1-9][0-9]{0,2}")||Integer.parseInt(s)>255)return false;
        int a=Integer.parseInt(parts[0]),b=Integer.parseInt(parts[1]);
        return a==10||a==192&&b==168||a==172&&b>=16&&b<=31;
    }
    /** Told when this device gets a home while it had none */
    Runnable firstPaired;
    synchronized void pair(String addr,String password)throws Exception{
        boolean first=!paired();
        SharedPreferences.Editor change=prefs.edit();
        if(password.startsWith("home1.")){
            if(password.length()>8192)throw new IOException("Invalid setup code");
            JSONObject invite=new JSONObject(new String(Base64.decode(password.substring(6),2), StandardCharsets.UTF_8));
            JSONObject server=invite.getJSONObject("server");
            String cert=server.getString("cert"),name=server.getString("name");
            int port=server.getInt("port");
            addr=server.getString("host");password=invite.getString("password");
            if(paired()&&!cert.equals(prefs.getString("homeCertificate","")))throw new IOException("Already paired");
            if(!privateIP(addr)||port<1024||port>65535||password.length()<20||name.isEmpty()||name.length()>48)
                throw new IOException("Invalid setup code");
            java.security.cert.CertificateFactory.getInstance("X.509").generateCertificate(new ByteArrayInputStream(Base64.decode(cert,2)));
            change.putString("homeCertificate",cert).putInt("homePort",port).putString("homeName",name)
                .putBoolean("localHostOnly",server.getBoolean("localOnly"));
            tls=null;
        }else throw new IOException("Paste the setup code of a home server");
        if(!password.isEmpty()){
            Cipher cipher=Cipher.getInstance("AES/GCM/NoPadding");cipher.init(Cipher.ENCRYPT_MODE,secret());
            byte[] data=cipher.doFinal(("iphone:"+password).getBytes(StandardCharsets.UTF_8));
            change.putString("auth",Base64.encodeToString(data,2)).putString("iv",Base64.encodeToString(cipher.getIV(),2));
        }
        host=addr;change.putString("host",host).apply();
        if(first&&paired()){
            List<String> own=new ArrayList<>();for(Mix m:mixes)own.add(m.id);
            Join.bring(dirty,deleted,own);version++;save();
            if(firstPaired!=null)firstPaired.run();
        }
    }
    static String text(InputStream in)throws IOException{
        try(InputStream src=in;ByteArrayOutputStream b=new ByteArrayOutputStream()){
            transfer(src,b,16*1024*1024);return b.toString("UTF-8");
        }
    }
    static void transfer(InputStream in,OutputStream out,long limit)throws IOException{
        byte[] buf=new byte[32768];int n;while((n=in.read(buf))>=0){limit-=n;if(limit<0)throw new IOException("File too large");out.write(buf,0,n);}
    }
    static String hex(byte[] data){StringBuilder b=new StringBuilder();for(byte x:data)b.append(String.format(Locale.ROOT,"%02x",x&255));return b.toString();}
    private SSLSocketFactory tls;
    private java.security.cert.Certificate leaf;
    synchronized SSLSocketFactory pinned()throws Exception{
        if(tls!=null)return tls;
        KeyStore roots=KeyStore.getInstance(KeyStore.getDefaultType());roots.load(null);
        if(!custom())throw new IOException("No home server is paired");
        try(InputStream in=new ByteArrayInputStream(Base64.decode(prefs.getString("homeCertificate",""),2))){
            leaf=java.security.cert.CertificateFactory.getInstance("X.509").generateCertificate(in);
            roots.setCertificateEntry("home",leaf);
        }
        TrustManagerFactory tm=TrustManagerFactory.getInstance(TrustManagerFactory.getDefaultAlgorithm());tm.init(roots);
        SSLContext ssl=SSLContext.getInstance("TLS");ssl.init(null,tm.getTrustManagers(),null);return tls=ssl.getSocketFactory();
    }
    HttpsURLConnection openHome(String path)throws Exception{
        if(!paired())throw new IOException("Pair your home server in Settings");
        Cipher cipher=Cipher.getInstance("AES/GCM/NoPadding");
        cipher.init(Cipher.DECRYPT_MODE,secret(),new GCMParameterSpec(128,Base64.decode(prefs.getString("iv",""),2)));
        byte[] auth=cipher.doFinal(Base64.decode(prefs.getString("auth",""),2));
        String endpoint=custom()?host:route.address(host);
        HttpsURLConnection h=(HttpsURLConnection)new URL("https://"+endpoint+":"+prefs.getInt("homePort",4533)+"/"+path).openConnection();
        // The name inside a home certificate is not its address: the exact certificate is what counts.
        h.setHostnameVerifier((name,session)->{
            try{
                return privateIP(name)
                    &&leaf!=null&&leaf.equals(session.getPeerCertificates()[0]);
            }catch(SSLPeerUnverifiedException rejected){return false;}
        });
        h.setSSLSocketFactory(pinned());h.setInstanceFollowRedirects(false);h.setConnectTimeout(4200);h.setReadTimeout(path.equals("cues")?5500:(path.equals("upload")||path.equals("download"))?90000:12000);
        h.setRequestMethod("POST");h.setRequestProperty("Authorization","Basic "+Base64.encodeToString(auth,2));
        return h;
    }
    /** The home answered, and said no */
    static final class Refused extends IOException{Refused(int code){super("Home server returned "+code);}}
    String home(String path,JSONObject body,Song song)throws Exception{return home(path,body,song,0);}
    /** `patience`: how many milliseconds to wait at most, instead of what is usual for this question */
    String home(String path,JSONObject body,Song song,int patience)throws Exception{
        HttpsURLConnection h=openHome(path);
        if(patience>0){h.setConnectTimeout(Math.min(patience,2500));h.setReadTimeout(patience);}
        String endpoint=h.getURL().getHost();
        boolean watching=path.equals("jukebox")&&body!=null&&
                ("follow".equals(body.optString("action"))||"status".equals(body.optString("action")));
        try {
            String result=exchange(h,path,body,song);
            if(watching)route.result(endpoint,true);
            return result;
        }catch(IOException failure){
            if(watching)route.result(endpoint,false);
            throw failure;
        }
    }
    private String exchange(HttpsURLConnection h,String path,JSONObject body,Song song)throws Exception{
        if(path.equals("playlists"))h.setRequestProperty("X-Listener",listener);
        if(song!=null)h.setRequestProperty("X-Song",(path.equals("lyrics")||path.equals("cues"))?song.key:song.remote);
        if(path.equals("upload")){
            h.setRequestProperty("X-Filename",Uri.encode(song.title+"."+song.ext));h.setDoOutput(true);h.setFixedLengthStreamingMode(file(song).length());
            try(InputStream in=new FileInputStream(file(song));OutputStream out=h.getOutputStream()){transfer(in,out,268435456);}
        } else if(body!=null)send(h,body);
        if(path.equals("cover")&&h.getResponseCode()==204)return "";
        if(h.getResponseCode()!=200)throw new Refused(h.getResponseCode());
        if(path.equals("cover")){
            File target=new File(ctx.getCacheDir(),song.key+".jpg");
            File tmp=File.createTempFile("cover",".tmp",ctx.getCacheDir());
            try(InputStream input=h.getInputStream();FileOutputStream out=new FileOutputStream(tmp)){
                transfer(input,out,4000000);
                if(!tmp.renameTo(target))throw new IOException("Cover cache unavailable");
            }finally{tmp.delete();}
            return "";
        }
        if(path.equals("download")){
            File tmp=File.createTempFile("song","tmp",ctx.getFilesDir());MessageDigest hash=MessageDigest.getInstance("SHA-256");
            try{
                try(InputStream in=new DigestInputStream(h.getInputStream(),hash);OutputStream out=new FileOutputStream(tmp)){transfer(in,out,268435456);}
                if(!song.key.startsWith("nd-")&&!song.key.equals(hex(hash.digest())))throw new IOException("Audio verification failed");
                if(!tmp.renameTo(file(song)))throw new IOException("Couldn’t save song");
                return "";
            }finally{tmp.delete();}
        }
        return text(h.getInputStream());
    }
    static void send(HttpURLConnection h,JSONObject o)throws Exception{
        h.setRequestProperty("Content-Type","application/json");h.setDoOutput(true);byte[] data=o.toString().getBytes(StandardCharsets.UTF_8);
        h.setFixedLengthStreamingMode(data.length);try(OutputStream out=h.getOutputStream()){out.write(data);}
    }
    Song importFile(Uri uri)throws Exception{
        String name=uri.getLastPathSegment();
        try(android.database.Cursor cur=ctx.getContentResolver().query(uri,null,null,null,null)){
            if(cur!=null&&cur.moveToFirst())name=cur.getString(cur.getColumnIndexOrThrow("_display_name"));
        }
        String ext=name.substring(name.lastIndexOf('.')+1).toLowerCase(Locale.ROOT);
        if(!ext.matches("mp3|m4a|flac|wav|aac|aif|aiff|alac"))throw new IOException("Unsupported audio type");
        MessageDigest sha=MessageDigest.getInstance("SHA-256");
        File tmp=File.createTempFile("add",".tmp",ctx.getFilesDir());
        try{
            try(InputStream in=new DigestInputStream(ctx.getContentResolver().openInputStream(uri),sha);FileOutputStream out=new FileOutputStream(tmp)){transfer(in,out,268435456);}
            MediaMetadataRetriever m=new MediaMetadataRetriever();
            Song s;
            try{
                m.setDataSource(tmp.getPath());
                String title=m.extractMetadata(7),artist=m.extractMetadata(2),duration=m.extractMetadata(9);
                s=new Song(hex(sha.digest()),title==null?name.substring(0,name.lastIndexOf('.')):title,artist==null?"Unknown artist":artist,ext,Double.parseDouble(duration)/1000);
            }finally{m.release();}
            if(!tmp.renameTo(file(s)))throw new IOException("Couldn’t import file");s.pending=true;return s;
        }finally{tmp.delete();}
    }
}
