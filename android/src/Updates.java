package io.github.lucaperullo.musyca;

import android.content.*;
import android.content.pm.*;
import android.database.*;
import android.net.Uri;
import android.os.*;
import java.io.*;
import java.net.*;
import java.security.MessageDigest;
import java.util.*;
import org.json.*;

/** A newer version of this app: looked for once a day, fetched here with one tap, and handed to Android, which asks
 * before it installs. Only where `Edition.UPDATES` names a place to look. */
final class Updates {
    static final class Found{
        final String version,address,sum,page;final long size;
        Found(String version,String address,String sum,String page,long size){this.version=version;this.address=address;this.sum=sum;this.page=page;this.size=size;}
        String weight(){return Math.max(1,Math.round(size/1e6))+" MB";}
    }
    /** What was found, newer than this app */
    static Found found;
    static boolean looking,unreachable;
    /** Percent fetched, or -1 */
    static int progress=-1;
    /** Told when any of this changes */
    static Runnable changed;
    private static final long DAY=86400000L;
    private static void tell(){if(changed!=null)changed.run();}

    static boolean here(){return !Edition.UPDATES.isEmpty();}
    static boolean wanted(Store db){return here()&&db.prefs.getBoolean("updates",true);}
    static String own(Context c){
        try{return c.getPackageManager().getPackageInfo(c.getPackageName(),0).versionName;}catch(PackageManager.NameNotFoundException never){return "0";}
    }
    /** Whether version `a` comes after `b`: 1.10.0 after 1.9.3 */
    static boolean after(String a,String b){
        int[] x=parts(a),y=parts(b);
        for(int i=0;i<Math.max(x.length,y.length);i++){
            int m=i<x.length?x[i]:0,n=i<y.length?y[i]:0;if(m!=n)return m>n;
        }
        return false;
    }
    private static int[] parts(String v){
        List<Integer> out=new ArrayList<>();
        for(String s:v.replaceFirst("^[vV]","").replaceFirst("[^0-9.].*$","").split("\\."))if(!s.isEmpty()&&s.length()<9)out.add(Integer.parseInt(s));
        return out.stream().mapToInt(i->i).toArray();
    }
    /** What the release says, null if it isn't newer or has no file for this app */
    static Found read(JSONObject release,String own){
        String version=release.optString("tag_name").replaceFirst("^[vV]","");
        if(release.optBoolean("draft")||release.optBoolean("prerelease")||!after(version,own))return null;
        JSONArray files=release.optJSONArray("assets");
        if(files!=null)for(int i=0;i<files.length();i++){
            JSONObject f=files.optJSONObject(i);if(!Edition.PACKAGE.equals(f.optString("name")))continue;
            String sum=f.optString("digest");
            return new Found(version,f.optString("browser_download_url"),sum.startsWith("sha256:")?sum.substring(7):"",release.optString("html_url"),f.optLong("size"));
        }
        return null;
    }

    /** What was found before the app was closed, unless it has been installed since */
    static void recall(Main a){
        if(!here()||found!=null)return;
        try{
            JSONObject o=new JSONObject(a.db.prefs.getString("updateFound","{}"));String version=o.optString("version");
            if(after(version,own(a)))found=new Found(version,o.getString("address"),o.optString("sum"),o.optString("page"),o.getLong("size"));
        }catch(JSONException none){found=null;}
    }
    private static void keep(Main a,Found next){
        a.db.prefs.edit().putString("updateFound",next==null?"{}":Store.obj("version",next.version,"address",next.address,"sum",next.sum,"page",next.page,"size",next.size).toString()).apply();
    }
    /** Once a day by itself, or at once when asked */
    static void look(Main a,boolean asked){
        long now=System.currentTimeMillis(),last=a.db.prefs.getLong("updatesLooked",0);
        if(!here()||looking||progress>=0||!asked&&(!wanted(a.db)||now-last<DAY&&now>=last))return;
        looking=true;unreachable=false;tell();
        String own=own(a);
        new Thread(()->{
            Found next=null;boolean failed=false;
            try{
                HttpURLConnection h=(HttpURLConnection)new URL(Edition.UPDATES).openConnection();
                h.setConnectTimeout(9000);h.setReadTimeout(12000);
                h.setRequestProperty("User-Agent",Edition.NAME);h.setRequestProperty("Accept","application/vnd.github+json");
                if(h.getResponseCode()!=200)throw new IOException("Answer "+h.getResponseCode());
                next=read(new JSONObject(Store.text(h.getInputStream())),own);
            }catch(Exception away){failed=true;}
            Found news=next;boolean lost=failed;
            a.runOnUiThread(()->{
                looking=false;unreachable=lost;
                if(!lost){
                    found=news;keep(a,news);a.db.prefs.edit().putLong("updatesLooked",now).apply();
                    // Said once for each version. It stays in Settings, About.
                    if(news!=null&&!asked&&!a.isDestroyed()&&!news.version.equals(a.db.prefs.getString("updateTold",""))){
                        a.db.prefs.edit().putString("updateTold",news.version).apply();
                        a.alerts.show(Edition.NAME+" "+news.version+" is here","A new version, "+news.weight(),null,R.drawable.ic_download,"Update",()->fetch(a));
                    }
                    File old=file(a);if(news==null&&old.exists()&&!old.delete())android.util.Log.w("Updates","An old file stays");
                }
                tell();
            });
        },"Updates").start();
    }

    private static File file(Context c){return new File(c.getCacheDir(),"update.apk");}
    /** Fetches the new version, makes sure it is whole and from the same maker, and lets Android install it. */
    static void fetch(Main a){
        Found next=found;if(next==null||progress>=0)return;
        progress=0;tell();
        Context c=a.getApplicationContext();File done=file(c);
        new Thread(()->{
            String fault=null;
            try{
                if(!done.exists()||!sum(done).equals(next.sum))download(next,done);
                if(!same(c,done)){done.delete();fault="The file isn’t from the maker of this app. Nothing was installed.";}
            }catch(IOException e){fault=e.getMessage()!=null&&e.getMessage().startsWith("!")?e.getMessage().substring(1):"Check your connection and try again.";}
            catch(Exception e){fault="Something went wrong. Try again later.";}
            String why=fault;
            a.runOnUiThread(()->{
                progress=-1;tell();
                if(why!=null){a.alerts.show("Couldn’t update",why,null,R.drawable.ic_triangle_alert,null,null);return;}
                if(!a.isDestroyed())install(a);
            });
        },"Update").start();
    }
    private static void download(Found next,File done)throws Exception{
        File part=new File(done.getPath()+".part");
        HttpURLConnection h=(HttpURLConnection)new URL(next.address).openConnection();
        h.setConnectTimeout(12000);h.setReadTimeout(20000);h.setRequestProperty("User-Agent",Edition.NAME);
        if(h.getResponseCode()!=200)throw new IOException("Answer "+h.getResponseCode());
        MessageDigest hash=MessageDigest.getInstance("SHA-256");long got=0;
        try(InputStream in=h.getInputStream();OutputStream out=new FileOutputStream(part)){
            byte[] b=new byte[65536];int n;
            while((n=in.read(b))>=0){
                got+=n;if(got>next.size+1)throw new IOException("!The file is larger than announced. Nothing was installed.");
                out.write(b,0,n);hash.update(b,0,n);
                int now=(int)(100*got/Math.max(1,next.size));
                if(now!=progress){progress=now;new Handler(Looper.getMainLooper()).post(Updates::tell);}
            }
        }
        if(got!=next.size||!next.sum.isEmpty()&&!Store.hex(hash.digest()).equals(next.sum)){part.delete();throw new IOException("!The file arrived damaged. Try again.");}
        if(!part.renameTo(done))throw new IOException("!There is no room for the new version.");
    }
    private static String sum(File f)throws Exception{
        MessageDigest hash=MessageDigest.getInstance("SHA-256");
        try(InputStream in=new FileInputStream(f)){byte[] b=new byte[65536];int n;while((n=in.read(b))>=0)hash.update(b,0,n);}
        return Store.hex(hash.digest());
    }
    /** The same app, newer, and signed with the same key. Android checks this again. */
    private static boolean same(Context c,File f)throws Exception{
        PackageManager m=c.getPackageManager();int signed=PackageManager.GET_SIGNING_CERTIFICATES;
        PackageInfo mine=m.getPackageInfo(c.getPackageName(),signed),next=m.getPackageArchiveInfo(f.getPath(),signed);
        return next!=null&&next.signingInfo!=null&&next.packageName.equals(mine.packageName)&&next.getLongVersionCode()>mine.getLongVersionCode()
            &&Arrays.equals(next.signingInfo.getApkContentsSigners(),mine.signingInfo.getApkContentsSigners());
    }
    /** The person is in Android's settings to allow it */
    private static boolean allowing;
    static void back(Main a){
        if(!allowing)return;
        allowing=false;if(a.getPackageManager().canRequestPackageInstalls()&&file(a).exists())install(a);
    }
    private static void install(Main a){
        if(!a.getPackageManager().canRequestPackageInstalls()){
            new android.app.AlertDialog.Builder(a).setTitle("Let "+Edition.NAME+" update itself")
                .setMessage("Android wants your OK for this once. Switch on “Allow from this source” on the next page, then go back.")
                .setNegativeButton("Not now",null).setPositiveButton("Continue",(d,k)->{
                    allowing=true;
                    try{a.startActivity(new Intent(android.provider.Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,Uri.parse("package:"+a.getPackageName())));}
                    catch(ActivityNotFoundException none){allowing=false;open(a);}
                }).show();
            return;
        }
        open(a);
    }
    private static void open(Main a){
        Uri at=Uri.parse("content://"+a.getPackageName()+".update/"+Edition.PACKAGE);
        try{a.startActivity(new Intent(Intent.ACTION_VIEW).setDataAndType(at,"application/vnd.android.package-archive").addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION));}
        catch(ActivityNotFoundException none){a.alerts.show("Couldn’t update","This phone doesn’t let apps install a new version.",null,R.drawable.ic_triangle_alert,null,null);}
    }
    /** Lets Android's installer read the fetched file, and nobody else */
    public static final class Shelf extends ContentProvider{
        public boolean onCreate(){return true;}
        public ParcelFileDescriptor openFile(Uri uri,String mode)throws FileNotFoundException{
            if(!"r".equals(mode))throw new FileNotFoundException();
            return ParcelFileDescriptor.open(file(getContext()),ParcelFileDescriptor.MODE_READ_ONLY);
        }
        public String getType(Uri uri){return "application/vnd.android.package-archive";}
        public Cursor query(Uri uri,String[] fields,String where,String[] args,String order){
            MatrixCursor c=new MatrixCursor(new String[]{"_display_name","_size"});c.addRow(new Object[]{Edition.PACKAGE,file(getContext()).length()});return c;
        }
        public Uri insert(Uri uri,ContentValues v){return null;}
        public int delete(Uri uri,String where,String[] args){return 0;}
        public int update(Uri uri,ContentValues v,String where,String[] args){return 0;}
    }
    private Updates(){}
}
