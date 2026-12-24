package io.github.lucaperullo.musyca;

import android.content.Context;
import android.net.*;
import android.net.nsd.*;
import android.os.Handler;
import java.net.Inet4Address;
import java.nio.charset.StandardCharsets;
import java.util.*;

// Homes say that they are there (DNS-SD). This only listens, and only while the app is in front.
// What it hears is a claim: nothing is trusted until the certificate matches the announced id.
// Everything here happens on the main thread.
final class Nearby {
    static final class Home{
        final String id,name,host;final int port;final boolean open;
        Home(String id,String name,String host,int port,boolean open){this.id=id;this.name=name;this.host=host;this.port=port;this.open=open;}
    }
    private final NsdManager nsd;
    private final ConnectivityManager connections;
    private final Handler ui;
    private final Runnable changed;
    /** By the name of the announcement */
    private final Map<String,Home> seen=new LinkedHashMap<>();
    private final Set<String> confirmed=new HashSet<>();
    private final ArrayDeque<NsdServiceInfo> waiting=new ArrayDeque<>();
    private NsdManager.DiscoveryListener ear;
    private ConnectivityManager.NetworkCallback watch;
    private Network network;
    private boolean resolving;
    private int round;

    Nearby(Context context,Handler main,Runnable changed){
        nsd=context.getSystemService(NsdManager.class);
        connections=context.getSystemService(ConnectivityManager.class);
        ui=main;this.changed=changed;
    }
    /** Each home once, by name */
    List<Home> homes(){
        Map<String,Home> all=new HashMap<>();
        for(Home home:seen.values())all.put(home.id,home);
        List<Home> list=new ArrayList<>(all.values());
        list.sort(Comparator.comparing((Home h)->h.name,String.CASE_INSENSITIVE_ORDER).thenComparing(h->h.id));
        return list;
    }
    void start(){
        if(ear!=null||nsd==null)return;
        browse();
        if(watch!=null||connections==null)return;
        ConnectivityManager.NetworkCallback made=new ConnectivityManager.NetworkCallback(){
            public void onAvailable(Network next){
                if(watch!=this)return;
                boolean moved=network!=null&&!network.equals(next);network=next;
                // Another network: what was heard in the last one says nothing about this one.
                if(moved){seen.clear();changed.run();unbrowse();browse();}
            }
        };
        watch=made;
        try{connections.registerDefaultNetworkCallback(made,ui);}catch(RuntimeException unavailable){watch=null;}
    }
    /** Asks the network once more: a home may be back at another address. */
    void look(){if(ear!=null){unbrowse();browse();}}
    void stop(){
        unbrowse();
        if(watch!=null)try{connections.unregisterNetworkCallback(watch);}catch(RuntimeException ignored){}
        watch=null;
    }
    private void unbrowse(){
        round++;waiting.clear();resolving=false;
        NsdManager.DiscoveryListener old=ear;ear=null;
        if(old!=null)try{nsd.stopServiceDiscovery(old);}catch(RuntimeException ignored){}
    }
    private void browse(){
        int now=++round;confirmed.clear();
        NsdManager.DiscoveryListener made=new NsdManager.DiscoveryListener(){
            public void onDiscoveryStarted(String type){}
            public void onDiscoveryStopped(String type){}
            public void onStopDiscoveryFailed(String type,int error){}
            public void onStartDiscoveryFailed(String type,int error){NsdManager.DiscoveryListener me=this;ui.post(()->{if(ear==me)ear=null;});}
            public void onServiceFound(NsdServiceInfo info){ui.post(()->{if(now==round){waiting.add(info);next();}});}
            public void onServiceLost(NsdServiceInfo info){ui.post(()->{if(now==round&&seen.remove(info.getServiceName())!=null)changed.run();});}
        };
        ear=made;
        try{nsd.discoverServices("_musyca._tcp",NsdManager.PROTOCOL_DNS_SD,made);}
        catch(RuntimeException unavailable){ear=null;return;}
        // What was there before and doesn't answer any more has gone while nobody listened.
        ui.postDelayed(()->{if(now==round&&seen.keySet().retainAll(confirmed))changed.run();},6000);
    }
    @SuppressWarnings("deprecation") // Also supports Android 10–13
    private void next(){
        if(resolving)return;
        NsdServiceInfo info=waiting.poll();if(info==null)return;
        // Older Android answers about one at a time only, and now and then not at all.
        resolving=true;int now=round;
        Runnable silent=()->{if(now==round){resolving=false;next();}};
        ui.postDelayed(silent,5000);
        try{
            nsd.resolveService(info,new NsdManager.ResolveListener(){
                public void onResolveFailed(NsdServiceInfo s,int error){
                    ui.post(()->{
                        ui.removeCallbacks(silent);if(now!=round)return;
                        resolving=false;
                        if(error==NsdManager.FAILURE_ALREADY_ACTIVE)ui.postDelayed(()->{if(now==round){waiting.add(info);next();}},1200);
                        next();
                    });
                }
                public void onServiceResolved(NsdServiceInfo s){
                    ui.post(()->{ui.removeCallbacks(silent);if(now!=round)return;resolving=false;heard(s);next();});
                }
            });
        }catch(RuntimeException e){ui.removeCallbacks(silent);resolving=false;}
    }
    private void heard(NsdServiceInfo s){
        String id=text(s,"id"),name=text(s,"n");
        if(!"1".equals(text(s,"v"))||!id.matches("[0-9a-f]{32}")||!(s.getHost() instanceof Inet4Address))return;
        String host=s.getHost().getHostAddress();int port=s.getPort();
        if(!Store.privateIP(host)||port<1024)return;
        if(name.isEmpty())name="Home";
        confirmed.add(s.getServiceName());
        seen.put(s.getServiceName(),new Home(id,name.substring(0,Math.min(48,name.length())),host,port,"open".equals(text(s,"join"))));
        changed.run();
    }
    private static String text(NsdServiceInfo s,String key){byte[] b=s.getAttributes().get(key);return b==null?"":new String(b,StandardCharsets.UTF_8);}
}
