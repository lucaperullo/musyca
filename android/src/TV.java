package io.github.lucaperullo.musyca;

import android.content.Context;
import android.net.nsd.*;
import android.os.*;
import java.io.*;
import java.net.*;
import java.nio.charset.StandardCharsets;
import java.security.cert.X509Certificate;
import java.util.*;
import java.util.concurrent.*;
import java.util.function.Consumer;
import java.util.regex.*;
import javax.net.ssl.*;
import org.json.*;

/** A TV that plays a song's video in its own YouTube app. This app only says what to play and is the
 * remote control. A TV is found by Google Cast or DIAL, or linked with the code its YouTube app shows. */
final class TV {
    static final String GONE="The TV didn’t answer. Check that it is on and in the same Wi-Fi.",SHUT="The TV couldn’t open YouTube.";
    static final String LOUNGE="https://www.youtube.com/api/lounge/",YOUTUBE="233637DE"; // YouTube's number among the Cast apps
    static final Pattern HOME=Pattern.compile("(10\\.|127\\.|169\\.254\\.|192\\.168\\.|172\\.(1[6-9]|2\\d|3[01])\\.).*");
    final String id,name,kind;
    /** The number YouTube knows a linked TV by, or where a found one is */
    String screen="",address="",app="";
    int port;
    TV(String id,String name,String kind){this.id=id;this.name=name;this.kind=kind;}
    boolean linked(){return kind.equals("code");}
    String way(){return linked()?"Linked with a code":kind.equals("cast")?"Google Cast":"YouTube on the TV";}
    public boolean equals(Object o){return o instanceof TV t&&t.id.equals(id);}
    public int hashCode(){return id.hashCode();}

    static List<TV> remembered(Store db){
        List<TV> all=new ArrayList<>();
        try{
            JSONArray list=new JSONArray(db.prefs.getString("tvs","[]"));
            for(int i=0;i<list.length();i++){JSONObject o=list.getJSONObject(i);all.add(code(o.getString("screen"),o.getString("name")));}
        }catch(JSONException ignored){}
        return all;
    }
    static void remember(Store db,List<TV> all){
        JSONArray list=new JSONArray();
        for(TV tv:all.subList(0,Math.min(12,all.size())))list.put(Store.obj("screen",tv.screen,"name",tv.name));
        db.prefs.edit().putString("tvs",list.toString()).apply();
    }
    static TV code(String screen,String name){TV tv=new TV("code:"+screen,name,"code");tv.screen=screen;return tv;}

    // ---- Finding them

    /** Every TV in this Wi-Fi with YouTube. Takes about four seconds, away from the main thread. */
    static List<TV> find(Context context){
        Map<String,TV> found=new ConcurrentHashMap<>();
        Thread dial=new Thread(()->dial(found),"TVs");dial.start();
        cast(context,found);
        try{dial.join(8000);}catch(InterruptedException ignored){}
        List<TV> all=new ArrayList<>(found.values());
        // One that answers both ways is listed once, as a Cast device.
        all.removeIf(tv->!tv.kind.equals("cast")&&found.values().stream().anyMatch(it->it.kind.equals("cast")&&it.address.equals(tv.address)));
        all.sort(Comparator.comparing(tv->tv.name,String.CASE_INSENSITIVE_ORDER));
        return all;
    }
    private static void cast(Context context,Map<String,TV> found){
        NsdManager nsd=context.getSystemService(NsdManager.class);
        BlockingQueue<NsdServiceInfo> seen=new LinkedBlockingQueue<>();
        NsdManager.DiscoveryListener ear=new NsdManager.DiscoveryListener(){
            public void onStartDiscoveryFailed(String type,int e){}
            public void onStopDiscoveryFailed(String type,int e){}
            public void onDiscoveryStarted(String type){}
            public void onDiscoveryStopped(String type){}
            public void onServiceFound(NsdServiceInfo s){seen.add(s);}
            public void onServiceLost(NsdServiceInfo s){}
        };
        long end=SystemClock.elapsedRealtime()+3800;
        try{
            nsd.discoverServices("_googlecast._tcp",NsdManager.PROTOCOL_DNS_SD,ear);
            for(long left;(left=end-SystemClock.elapsedRealtime())>0;){
                NsdServiceInfo service=seen.poll(left,TimeUnit.MILLISECONDS);if(service==null)break;
                // It answers about one at a time only.
                CountDownLatch done=new CountDownLatch(1);
                nsd.resolveService(service,new NsdManager.ResolveListener(){
                    public void onResolveFailed(NsdServiceInfo s,int e){done.countDown();}
                    public void onServiceResolved(NsdServiceInfo s){
                        String id=text(s,"id"),name=text(s,"fn"),can=text(s,"ca");
                        // The first capability is a picture. Speakers have none.
                        if(s.getHost()!=null&&!id.isEmpty()&&can.matches("\\d{1,9}")&&(Integer.parseInt(can)&1)==1){
                            TV tv=new TV("cast:"+id,name.isEmpty()?"TV":name,"cast");
                            tv.address=s.getHost().getHostAddress();tv.port=s.getPort();found.put(tv.id,tv);
                        }
                        done.countDown();
                    }
                });
                done.await(1500,TimeUnit.MILLISECONDS);
            }
        }catch(Exception e){android.util.Log.w("TV","Cast devices can't be looked for");}
        finally{try{nsd.stopServiceDiscovery(ear);}catch(IllegalArgumentException never){}}
    }
    private static String text(NsdServiceInfo s,String key){byte[] b=s.getAttributes().get(key);return b==null?"":new String(b,StandardCharsets.UTF_8);}

    private static void dial(Map<String,TV> found){
        Set<String> seen=new HashSet<>();
        try(DatagramSocket socket=new DatagramSocket()){
            byte[] ask="M-SEARCH * HTTP/1.1\r\nHOST: 239.255.255.250:1900\r\nMAN: \"ssdp:discover\"\r\nMX: 1\r\nST: urn:dial-multiscreen-org:service:dial:1\r\n\r\n".getBytes();
            DatagramPacket question=new DatagramPacket(ask,ask.length,InetAddress.getByName("239.255.255.250"),1900);
            socket.send(question);socket.setSoTimeout(700);
            long end=SystemClock.elapsedRealtime()+3000;boolean again=false;
            while(SystemClock.elapsedRealtime()<end){
                DatagramPacket answer=new DatagramPacket(new byte[4096],4096);
                try{socket.receive(answer);}catch(SocketTimeoutException quiet){if(!again){again=true;socket.send(question);}continue;}
                Matcher place=Pattern.compile("(?im)^location:\\s*(\\S+)").matcher(new String(answer.getData(),0,answer.getLength(),StandardCharsets.UTF_8));
                if(place.find()&&seen.add(place.group(1)))try{
                    Answer about=http("GET",place.group(1),null,4000);
                    String apps=about.header("application-url");if(apps.isEmpty())continue;
                    String app=apps.replaceAll("/?$","/")+"YouTube";
                    if(http("GET",app,null,4000).code!=200)continue;
                    String name=xml(about.body,"friendlyName"),udn=xml(about.body,"UDN");
                    TV tv=new TV("dial:"+(udn.isEmpty()?place.group(1):udn),name.isEmpty()?"TV":name,"dial");
                    tv.app=app;tv.address=new URL(app).getHost();found.put(tv.id,tv);
                }catch(IOException ignored){}
            }
        }catch(IOException e){android.util.Log.w("TV","TVs can't be looked for");}
    }
    private static String xml(String text,String tag){
        Matcher m=Pattern.compile("<(?:\\w+:)?"+tag+"[^>]*>([^<]*)<").matcher(text);
        return m.find()?m.group(1).replace("&lt;","<").replace("&gt;",">").replace("&quot;","\"").replace("&apos;","'").replace("&amp;","&").trim():"";
    }

    static final class Answer{
        int code;String head="",body="";
        String header(String name){Matcher m=Pattern.compile("(?im)^"+name+":\\s*(\\S+)").matcher(head);return m.find()?m.group(1):"";}
    }
    /** TVs answer this one question without encryption, so it goes only to addresses at home. */
    private static Answer http(String method,String place,String body,int patience)throws IOException{
        URL url=new URL(place);
        if(!url.getProtocol().equals("http")||!HOME.matcher(url.getHost()).matches())throw new IOException("Not at home");
        int port=url.getPort()<0?80:url.getPort();
        try(Socket socket=new Socket()){
            socket.connect(new InetSocketAddress(url.getHost(),port),patience);socket.setSoTimeout(patience);
            byte[] data=body==null?new byte[0]:body.getBytes(StandardCharsets.UTF_8);
            String ask=method+" "+(url.getFile().isEmpty()?"/":url.getFile())+" HTTP/1.1\r\nHost: "+url.getHost()+":"+port+"\r\nConnection: close\r\n"
                +(body==null?"":"Content-Type: text/plain; charset=utf-8\r\nContent-Length: "+data.length+"\r\n")+"\r\n";
            OutputStream out=socket.getOutputStream();out.write(ask.getBytes(StandardCharsets.UTF_8));out.write(data);out.flush();
            ByteArrayOutputStream all=new ByteArrayOutputStream();byte[] part=new byte[4096];
            Answer a=new Answer();
            try{for(int n;(n=socket.getInputStream().read(part))>0&&all.size()<300000;){
                all.write(part,0,n);
                // Some keep the line open all the same, so the length counts.
                String text=all.toString("UTF-8");int cut=text.indexOf("\r\n\r\n");
                if(cut>0){a.head=text.substring(0,cut);String size=a.header("content-length");if(size.matches("\\d{1,7}")&&all.size()>=cut+4+Integer.parseInt(size))break;}
            }}catch(SocketTimeoutException e){if(a.head.isEmpty())throw e;}
            String text=all.toString("UTF-8");int cut=text.indexOf("\r\n\r\n");
            if(cut<0||text.length()<12)throw new IOException("No answer");
            a.head=text.substring(0,cut);a.body=text.substring(cut+4);a.code=Integer.parseInt(text.substring(9,12));
            return a;
        }catch(NumberFormatException e){throw new IOException("No answer");}
    }

    // ---- Opening YouTube there. Each way ends in the number YouTube knows the screen by

    private String openDial()throws Exception{
        Answer now;
        try{now=http("GET",app,null,5000);}catch(IOException e){throw new IOException(GONE);}
        String known=xml(now.body,"screenId");
        if(xml(now.body,"state").equals("running")&&!known.isEmpty())return known;
        // The TV registers itself under this code once YouTube is open.
        String code=UUID.randomUUID().toString();
        try{if(http("POST",app,"pairingCode="+code+"&theme=cl",20000).code/100!=2)throw new IOException();}catch(IOException e){throw new IOException(SHUT);}
        for(int i=0;i<15;i++){
            Thread.sleep(1500);
            try{JSONObject s=screenFor(code);if(s!=null)return s.getString("screenId");}catch(IOException again){}
        }
        throw new IOException(GONE);
    }

    private static byte[] pack(String to,String space,JSONObject payload)throws IOException{
        ByteArrayOutputStream body=new ByteArrayOutputStream();
        body.write(8);body.write(0);
        String[] fields={"musyca",to,"urn:x-cast:com.google."+space};
        for(int i=0;i<3;i++)field(body,i+2,fields[i]);
        body.write(40);body.write(0);field(body,6,payload.toString());
        return java.nio.ByteBuffer.allocate(4+body.size()).putInt(body.size()).put(body.toByteArray()).array();
    }
    private static void field(ByteArrayOutputStream out,int number,String text)throws IOException{
        byte[] data=text.getBytes(StandardCharsets.UTF_8);out.write(number<<3|2);
        int left=data.length;while(left>127){out.write(left&127|128);left>>>=7;}
        out.write(left);out.write(data);
    }
    /** {from, payload} of one message of the Cast protocol */
    private static String[] unpack(byte[] body){
        String[] fields=new String[16];int[] at={0};
        while(at[0]<body.length){
            int key=(int)number(body,at),size=(int)number(body,at);
            if((key&7)!=2)continue;
            if(size<0||at[0]+size>body.length)break;
            if(key>>3<16)fields[key>>3]=new String(body,at[0],size,StandardCharsets.UTF_8);
            at[0]+=size;
        }
        return new String[]{fields[2],fields[6]==null?"{}":fields[6]};
    }
    private static long number(byte[] body,int[] at){long value=0;for(int shift=0;at[0]<body.length;shift+=7){int b=body[at[0]++];value|=(long)(b&127)<<shift;if(b>=0)break;}return value;}

    private String openCast()throws Exception{
        SSLContext tls=SSLContext.getInstance("TLS");
        // A TV signs its own certificate, so there is no one to vouch for it. Nothing secret is sent.
        tls.init(null,new TrustManager[]{new X509TrustManager(){
            public void checkClientTrusted(X509Certificate[] c,String s){}
            public void checkServerTrusted(X509Certificate[] c,String s){}
            public X509Certificate[] getAcceptedIssuers(){return new X509Certificate[0];}
        }},null);
        try(Socket plain=new Socket()){
            plain.connect(new InetSocketAddress(address,port),6000);
            SSLSocket socket=(SSLSocket)tls.getSocketFactory().createSocket(plain,address,port,true);
            socket.setSoTimeout(1500);
            OutputStream out=socket.getOutputStream();DataInputStream in=new DataInputStream(new BufferedInputStream(socket.getInputStream()));
            out.write(pack("receiver-0","cast.tp.connection",Store.obj("type","CONNECT")));
            out.write(pack("receiver-0","cast.receiver",Store.obj("type","LAUNCH","appId",YOUTUBE,"requestId",1)));
            String youtube="";long end=SystemClock.elapsedRealtime()+25000;
            while(SystemClock.elapsedRealtime()<end){
                in.mark(8);int size;
                try{size=in.readInt();}catch(SocketTimeoutException quiet){
                    in.reset();if(!youtube.isEmpty())out.write(pack(youtube,"youtube.mdx",Store.obj("type","getMdxSessionStatus")));continue;
                }
                if(size<0||size>1<<20)break;
                socket.setSoTimeout(8000);byte[] body=new byte[size];in.readFully(body);socket.setSoTimeout(1500);
                String[] message=unpack(body);JSONObject said;try{said=new JSONObject(message[1]);}catch(JSONException other){continue;}
                String type=said.optString("type");
                if(type.equals("PING"))out.write(pack(message[0],"cast.tp.heartbeat",Store.obj("type","PONG")));
                if(type.equals("LAUNCH_ERROR"))throw new IOException(SHUT);
                JSONObject status=said.optJSONObject("status");JSONArray apps=status==null?null:status.optJSONArray("applications");
                for(int i=0;apps!=null&&i<apps.length();i++){
                    JSONObject one=apps.getJSONObject(i);String place=one.optString("transportId");
                    if(!one.optString("appId").equals(YOUTUBE)||place.isEmpty()||place.equals(youtube))continue;
                    youtube=place;
                    out.write(pack(youtube,"cast.tp.connection",Store.obj("type","CONNECT")));
                    out.write(pack(youtube,"youtube.mdx",Store.obj("type","getMdxSessionStatus")));
                }
                JSONObject data=said.optJSONObject("data");
                if(type.equals("mdxSessionStatus")&&data!=null&&!data.optString("screenId").isEmpty())return data.getString("screenId");
            }
        }catch(IOException e){throw SHUT.equals(e.getMessage())?e:new IOException(GONE);}
        throw new IOException(GONE);
    }

    private static String form(Object... pairs)throws IOException{
        StringBuilder s=new StringBuilder();
        for(int i=0;i<pairs.length;i+=2)s.append(i==0?"":"&").append(pairs[i]).append('=').append(URLEncoder.encode(String.valueOf(pairs[i+1]),"UTF-8"));
        return s.toString();
    }
    private static HttpURLConnection lounge(String path,String body,int patience)throws IOException{
        HttpURLConnection h=(HttpURLConnection)new URL(LOUNGE+path).openConnection();
        h.setConnectTimeout(9000);h.setReadTimeout(patience);h.setUseCaches(false);
        if(body!=null){
            h.setRequestMethod("POST");h.setDoOutput(true);h.setRequestProperty("Content-Type","application/x-www-form-urlencoded");
            try(OutputStream out=h.getOutputStream()){out.write(body.getBytes(StandardCharsets.UTF_8));}
        }
        return h;
    }
    private static JSONObject screenFor(String code)throws Exception{
        HttpURLConnection h=lounge("pairing/get_screen",form("pairing_code",code),12000);
        return h.getResponseCode()==200?new JSONObject(Store.text(h.getInputStream())).optJSONObject("screen"):null;
    }
    /** The TV behind the code from YouTube's settings, for next time as well */
    static TV link(String code)throws Exception{
        String digits=code.replaceAll("\\D","");
        JSONObject s=digits.length()<10?null:screenFor(digits);
        if(s==null)throw new IOException("That code isn’t valid any more. Ask the TV for a new one.");
        return code(s.getString("screenId"),s.optString("name").isEmpty()?"TV":s.getString("name"));
    }

    // ---- The remote control

    /** What changed on the TV. The empty fields didn't. */
    static final class Event{String video;Long position,duration;Boolean playing,loading,advert;Integer volume;boolean ended,gone;}

    static final class Remote{
        final Consumer<Event> tell;final String screen,me=UUID.randomUUID().toString();
        final Handler main=new Handler(Looper.getMainLooper());
        /** One after another, in the order they were asked for */
        final ExecutorService hand=Executors.newSingleThreadExecutor();
        volatile String token="",sid="",session="";
        volatile boolean open=true;
        volatile HttpURLConnection listening;
        int last,turn=1,sent;

        /** Connects, away from the main thread. `tell` hears on the main one. */
        Remote(TV tv,Consumer<Event> tell)throws Exception{
            this.tell=tell;
            screen=tv.kind.equals("cast")?tv.openCast():tv.kind.equals("dial")?tv.openDial():tv.screen;
            start();
            Thread ear=new Thread(this::listen,"TV");ear.setDaemon(true);ear.start();
        }
        synchronized String query(Object... more)throws IOException{
            String q="bc/bind?"+form("device","REMOTE_CONTROL","id",me,"name",Edition.NAME,"app","youtube-desktop","mdx-version",3,"loungeIdToken",token,"VER",8,"CVER",1,"v",2);
            if(!sid.isEmpty())q+="&"+form("SID",sid,"gsessionid",session);
            return q+"&"+form(more);
        }
        synchronized int turn(){return turn++;}
        synchronized void start()throws Exception{
            HttpURLConnection h=lounge("pairing/get_lounge_token_batch",form("screen_ids",screen),12000);
            JSONArray screens=h.getResponseCode()==200?new JSONObject(Store.text(h.getInputStream())).optJSONArray("screens"):null;
            token=screens==null||screens.length()==0?"":screens.getJSONObject(0).optString("loungeToken");
            if(token.isEmpty())throw new IOException("This TV has to be linked again.");
            sid=session="";last=sent=0;
            h=lounge(query("RID",turn()),"count=0",12000);
            if(h.getResponseCode()!=200)throw new IOException(GONE);
            read(h);
            if(sid.isEmpty())throw new IOException(GONE);
        }
        /** The answers are pieces of JSON, each after its length in characters. */
        void read(HttpURLConnection h)throws Exception{
            try(Reader in=new BufferedReader(new InputStreamReader(h.getInputStream(),StandardCharsets.UTF_8))){
                StringBuilder size=new StringBuilder();
                for(int c;(c=in.read())>=0;){
                    if(c!='\n'){if(size.length()<12)size.append((char)c);continue;}
                    String digits=size.toString().trim();size.setLength(0);
                    if(!digits.matches("\\d{1,8}"))continue;
                    char[] part=new char[Integer.parseInt(digits)];int have=0;
                    for(int n;have<part.length&&(n=in.read(part,have,part.length-have))>0;)have+=n;
                    if(have<part.length)return;
                    JSONArray events=new JSONArray(new String(part));
                    for(int i=0;i<events.length();i++)heard(events.getJSONArray(i));
                }
            }
        }
        static Double value(JSONObject o,String key){String s=o==null?"":o.optString(key);try{return s.isEmpty()?null:Double.valueOf(s);}catch(NumberFormatException e){return null;}}
        void heard(JSONArray event)throws JSONException{
            last=Math.max(last,event.getInt(0));
            JSONArray what=event.getJSONArray(1);String name=what.optString(0);
            if(name.equals("c")){sid=what.getString(1);return;}
            if(name.equals("S")){session=what.getString(1);return;}
            JSONObject o=what.optJSONObject(1);Event e=new Event();
            if(name.equals("nowPlaying")||name.equals("onStateChange")){
                // 1081 is an advert, which YouTube shows on TVs. Its time and length aren't the song's.
                Double state=value(o,"state"),seconds=value(o,"currentTime"),length=value(o,"duration");boolean advert=state!=null&&state==1081;
                if(o!=null&&!o.optString("videoId").isEmpty())e.video=o.getString("videoId");
                if(!advert&&seconds!=null)e.position=Math.round(seconds*1000);
                if(!advert&&length!=null&&length>0)e.duration=Math.round(length*1000);
                if(state!=null){e.playing=state==1||state==3||advert;e.loading=state==3||advert;e.advert=advert;e.ended=state==0;}
            }else if(name.equals("onVolumeChanged")){Double v=value(o,"volume");if(v==null)return;e.volume=(int)Math.round(v);
            }else if(name.equals("loungeScreenDisconnected")){lost();return;
            }else return;
            say(e);
        }
        void say(Event e){main.post(()->{if(open||e.gone)tell.accept(e);});}
        void lost(){if(!open)return;open=false;hand.shutdown();Event e=new Event();e.gone=true;say(e);}
        void listen(){
            for(int failures=0;open&&failures<5;){
                long began=SystemClock.elapsedRealtime();
                try{
                    HttpURLConnection h=lounge(query("RID","rpc","CI",0,"AID",last,"TYPE","xmlhttp"),null,120000);listening=h;
                    if(h.getResponseCode()==200){read(h);failures=0;}else{failures++;if(open)start();}
                }catch(Exception e){if(SystemClock.elapsedRealtime()-began<5000)failures++;}
                if(open)SystemClock.sleep(failures>0?1000L*failures:100);
            }
            lost();
        }
        void send(String command,Object... fields){
            if(!open)return;
            try{hand.execute(()->{
                if(!open)return;
                try{
                    if(!post(command,fields)){start();if(!post(command,fields))throw new IOException();}
                }catch(Exception e){android.util.Log.w("TV","The TV did not take "+command);}
                sent++;
            });}catch(RejectedExecutionException over){}
        }
        boolean post(String command,Object... fields)throws Exception{
            Object[] all=new Object[6+fields.length];
            all[0]="count";all[1]=1;all[2]="ofs";all[3]=sent;all[4]="req0__sc";all[5]=command;
            for(int i=0;i<fields.length;i++)all[6+i]=i%2==0?"req0_"+fields[i]:fields[i];
            return lounge(query("RID",turn()),form(all),12000).getResponseCode()==200;
        }
        void play(List<String> ids,int index,long ms){
            // TVs take long lists badly. What follows is enough for hours.
            int from=Math.max(0,index-5);List<String> some=ids.subList(from,Math.min(ids.size(),from+100));
            send("setPlaylist","videoId",ids.get(index),"videoIds",String.join(",",some),"currentIndex",index-from,"currentTime",ms/1000,"audioOnly",false,"listId","");
        }
        void add(String id){send("addVideo","videoId",id);}
        void resume(){send("play");}
        void pause(){send("pause");}
        void seek(long ms){send("seekTo","newTime",ms/1000);}
        void volume(int level){send("setVolume","volume",Math.max(0,Math.min(100,level)));}
        void close(){
            if(!open)return;
            try{hand.execute(()->{
                try{lounge(query("RID",turn()),form("ui","","TYPE","terminate","clientDisconnectReason","MDX_SESSION_DISCONNECT_REASON_DISCONNECTED_BY_USER"),6000).getResponseCode();}catch(Exception ignored){}
                open=false;HttpURLConnection h=listening;if(h!=null)h.disconnect();
            });}catch(RejectedExecutionException over){}
            hand.shutdown();
        }
    }
}
