package io.github.lucaperullo.musyca;

import android.app.*;
import android.content.*;
import android.graphics.*;
import android.graphics.drawable.*;
import android.os.*;
import android.view.*;
import android.view.animation.*;
import android.widget.*;
import android.text.*;
import java.util.*;

abstract class UI extends Activity {
    static final int PINK=0xffff375f,WHITE=0xfffafafa,GREY=0xffa4a4ab,PALE=0xffc6c6cc,BLACK=0xff0a0a0b,SOFT=0x1affffff;
    int dp(float v){return Math.round(v*getResources().getDisplayMetrics().density);}
    int sw,sh,top,bottom,anchorX,anchorY;
    Store db;Playback player;
    static GradientDrawable shape(int color,int r,int edge){
        GradientDrawable g=new GradientDrawable();g.setColor(color);g.setCornerRadius(r);if(edge!=0)g.setStroke(1,edge);return g;
    }
    GradientDrawable gradient(int start,int end,int radius){
        GradientDrawable g=new GradientDrawable(GradientDrawable.Orientation.TOP_BOTTOM,new int[]{start,end});g.setCornerRadius(dp(radius));return g;
    }
    LinearLayout box(boolean horizontal){
        LinearLayout l=new LinearLayout(this);l.setOrientation(horizontal?0:1);l.setGravity(horizontal?Gravity.CENTER_VERTICAL:Gravity.START);
        l.setClipChildren(false);l.setClipToPadding(false);return l;
    }
    int size(int n){return n<0?n:dp(n);}
    <T extends View>T add(LinearLayout parent,T child,int w,int h,int... margin){
        LinearLayout.LayoutParams lp=new LinearLayout.LayoutParams(size(w),size(h),w==0||h==0?1:0);
        if(margin.length==4)lp.setMargins(dp(margin[0]),dp(margin[1]),dp(margin[2]),dp(margin[3]));
        parent.addView(child,lp);return child;
    }
    <T extends View>T at(FrameLayout parent,T child,int x,int y,int w,int h){
        FrameLayout.LayoutParams lp=new FrameLayout.LayoutParams(size(w),size(h));lp.leftMargin=dp(x);lp.topMargin=dp(y);parent.addView(child,lp);return child;
    }
    void gap(LinearLayout l,int n){if(l.getOrientation()==0)add(l,new Space(this),n,1);else add(l,new Space(this),1,n);}
    void pad(View v,int x,int y){v.setPadding(dp(x),dp(y),dp(x),dp(y));}
    TextView text(String title,float size,int colour,int weight){
        TextView t=new TextView(this);t.setText(title);t.setTextSize(size);t.setTextColor(colour);
        t.setGravity(Gravity.CENTER_VERTICAL);t.setIncludeFontPadding(false);t.setTypeface(Typeface.create(Typeface.DEFAULT,weight,false));
        t.setSingleLine(true);t.setEllipsize(TextUtils.TruncateAt.END);if(weight>500)t.setLetterSpacing(size>29?-.041f:-.018f);return t;
    }
    TextView label(String name,float size,int color){
        TextView t=text(name,size,color,600);t.setGravity(Gravity.CENTER);return t;
    }
    <T extends View>T tap(T v,Runnable r){
        v.setOnClickListener(x->r.run());
        v.setPointerIcon(PointerIcon.getSystemIcon(this,PointerIcon.TYPE_HAND));
        v.setOnHoverListener((x,e)->{
            if(!x.isEnabled()||x.isPressed())return false;
            int action=e.getActionMasked();
            if(action==MotionEvent.ACTION_HOVER_ENTER||action==MotionEvent.ACTION_HOVER_EXIT){
                boolean enter=action==MotionEvent.ACTION_HOVER_ENTER;
                float zoom=enter?(x instanceof ImageView?1.07f:1.014f):1;
                x.animate().scaleX(zoom).scaleY(zoom).translationZ(enter?dp(3):0)
                    .setInterpolator(Design.EASE).setDuration(150).start();
            }
            return false;
        });
        v.setOnTouchListener((x,e)->{
            boolean down=e.getActionMasked()==0;
            if(down){anchorX=(int)e.getRawX();anchorY=(int)e.getRawY();}
            if(down||e.getActionMasked()==1||e.getActionMasked()==3){
                boolean glass="optical".equals(x.getTag());
                if(glass && this instanceof Main a){
                    if(down)a.root.down(x);else a.root.up(x);
                }
                float scale=down?(glass?1.056f:x instanceof ImageView?.92f:x.getWidth()>dp(270)?.985f:.965f):1;
                float growY=glass&&down?1+dp(8)/(float)Math.max(1,x.getHeight()):scale;
                float growX=glass&&down?1+dp(16)/(float)Math.max(1,x.getWidth()):scale;
                x.animate().scaleX(growX).scaleY(growY).alpha(!down?1:glass?.60f:.70f)
                    .setInterpolator(glass?(down?TabLens.spring(26,.6,.36):TabLens.spring(15,.4,.64)):Design.EASE)
                    .setDuration(glass?(down?360:640):(down?100:160)).start();
            }return false;
        });return v;
    }
    ImageView icon(int res,int tint,int padding){
        ImageView i=new ImageView(this);i.setImageResource(res);i.setColorFilter(tint);pad(i,padding,padding);return i;
    }
    ImageView button(String desc,int res,int tint,int padding,Runnable r){
        ImageView i=tap(icon(res,tint,padding),r);i.setContentDescription(desc);return i;
    }
    <T extends View> T tintButton(T v,int smallInset){
        Drawable bg=shape(Design.SHAPE,dp(45),0);
        int left=v.getPaddingLeft(),top=v.getPaddingTop(),right=v.getPaddingRight(),bottom=v.getPaddingBottom();
        v.setBackground(new android.graphics.drawable.InsetDrawable(bg,0,dp(smallInset),0,dp(smallInset)));
        v.setPadding(left,top,right,bottom);
        v.setTag("optical");
        return v;
    }
    ImageView circle(String desc,int res,boolean pink,Runnable r){
        ImageView v=button(desc,res,WHITE,11,r);v.setTag("optical");GradientDrawable glass=gradient(pink?0xffff4f76:0x38ffffff,pink?0xffff2753:0x18ffffff,25);
        glass.setStroke(Math.max(1,dp(.65f)),pink?0x4cffffff:0x46ffffff);v.setBackground(glass);return v;
    }
    ImageView cover(Song song,int radius){
        ImageView i=new ImageView(this);
        i.setBackground(Design.sleeve(this,song));Design.continuous(i,dp(radius),false);
        i.setScaleType(ImageView.ScaleType.CENTER_CROP);
        boolean cached=song!=null&&Art.images.get(song.key)!=null;
        Art.request(db,song,b->{
            if(isDestroyed())return;
            i.setBackground(null);i.setImageBitmap(b);
            if(!cached&&i.isAttachedToWindow()){
                i.setAlpha(.64f);
                i.animate().alpha(1).setInterpolator(Design.EASE).setDuration(190).start();
            }
        });
        return i;
    }
    View mosaic(Mix m,int width){
        if(m.songs.size()<4)return cover(m.songs.isEmpty()?null:m.songs.get(0),13);
        FrameLayout grid=new FrameLayout(this);grid.setBackground(shape(BLACK,dp(13),0));Design.continuous(grid,dp(13),false);
        for(int i=0;i<4;i++)at(grid,cover(m.songs.get(i),0),i%2*(width/2+1),i/2*(width/2+1),width/2,width/2);
        return grid;
    }
    abstract void toast(String msg);
    void menu(String title,List<String> names,java.util.function.IntConsumer onPick){
        Dialog dialog=new Dialog(this);
        dialog.requestWindowFeature(Window.FEATURE_NO_TITLE);
        ScrollView scroll=new ScrollView(this);scrollRate(scroll);
        LinearLayout items=box(false);pad(items,8,7);scroll.addView(items);
        TextView heading=add(items,text(title,13,GREY,600),-1,39);pad(heading,15,0);
        for(int i=0;i<names.size();i++){
            int index=i;String name=names.get(i);
            boolean destructive=name.startsWith("Remove")||name.startsWith("Delete")||name.startsWith("Stop");
            LinearLayout row=add(items,tap(box(true),()->{dialog.dismiss();onPick.accept(index);}),-1,51);
            pad(row,14,0);
            int colour=destructive?PINK:WHITE;
            add(row,text(name,16,colour,510),0,-1);
            int glyph=switch(name){
                case "Add to home queue","Shared queue and volume" -> R.drawable.ic_audio_lines;
                case "Add to Playlist","Add songs","Add to end" -> R.drawable.ic_list_plus;
                case "New playlist","＋ New playlist" -> R.drawable.ic_plus;
                case "Find a line" -> R.drawable.ic_search;
                case "Edit playlist" -> R.drawable.ic_pencil;
                case "Save on this phone" -> R.drawable.ic_download;
                case "Sleep timer" -> R.drawable.ic_moon;
                case "Delete playlist","Remove from playlist" -> R.drawable.ic_trash_2;
                case "Play next" -> R.drawable.ic_skip_forward;
                case "Move up" -> R.drawable.ic_arrow_up;
                case "Move down" -> R.drawable.ic_arrow_down;
                case "This phone" -> R.drawable.ic_smartphone;
                case "Dislike" -> R.drawable.ic_thumbs_down;
                case "Laptop speakers · home files" -> R.drawable.ic_laptop;
                default -> name.startsWith("Never suggest ")?R.drawable.ic_x:0;
            };
            if(glyph!=0)add(row,icon(glyph,colour,0),21,21);
            if(i+1<names.size()){View divider=add(items,new View(this),-1,1,14,0,14,0);divider.setBackgroundColor(0x10ffffff);}
        }
        dialog.setContentView(scroll);dialog.setCanceledOnTouchOutside(true);
        Window win=dialog.getWindow();win.setBackgroundDrawable(shape(0xf02a2a2e,dp(28),0x38ffffff));
        if(Build.VERSION.SDK_INT>=31&&getWindowManager().isCrossWindowBlurEnabled()){
            win.setBackgroundBlurRadius(dp(23));win.setBackgroundDrawable(shape(0xbf29292e,dp(28),0x44ffffff));
        }
        int width=dp(Math.min(sw-28,316)),height=dp(Math.min(sh-top-bottom-36,53+52*names.size()));
        int x=Math.max(dp(14),Math.min(dp(sw-14)-width,anchorX-width/2));
        int y=Math.max(dp(top+8),Math.min(dp(sh-bottom-14)-height,anchorY-height/2));
        win.setGravity(Gravity.TOP|Gravity.START);win.setDimAmount(.23f);win.setWindowAnimations(0);
        WindowManager.LayoutParams layout=win.getAttributes();layout.x=x;layout.y=Math.max(0,y-dp(top));win.setAttributes(layout);
        dialog.show();win.setLayout(width,height);
        View v=win.getDecorView();v.setPivotX(anchorX-x);v.setPivotY(anchorY-y);
        v.setScaleX(.55f);v.setScaleY(.55f);v.setAlpha(.2f);
        v.animate().alpha(1).scaleX(1).scaleY(1).setInterpolator(TabLens.spring(25,1,.29)).setDuration(290).start();
    }
    void menu(String title,java.util.function.IntConsumer f,String... a){menu(title,Arrays.asList(a),f);}
    static String time(long ms){long s=Math.max(0,ms/1000);long m=s/60%60;return (s>=3600?s/3600+":"+(m<10?"0":""):"")+m+":"+(s%60<10?"0":"")+s%60;}
    static int darken(int c,float k){return Color.rgb((int)(Color.red(c)*k),(int)(Color.green(c)*k),(int)(Color.blue(c)*k));}
    void scrollRate(View v){if(Build.VERSION.SDK_INT>=35)v.setRequestedFrameRate(120f);}
    protected void onCreate(Bundle b){
        super.onCreate(b);
        Window win=getWindow();if(Build.VERSION.SDK_INT>=30)win.setDecorFitsSystemWindows(false);
        else win.getDecorView().setSystemUiVisibility(1792);
        Display display=getWindowManager().getDefaultDisplay();Display.Mode selected=display.getMode();
        for(Display.Mode m:display.getSupportedModes())if(m.getPhysicalWidth()==selected.getPhysicalWidth()&&m.getPhysicalHeight()==selected.getPhysicalHeight()&&m.getRefreshRate()>selected.getRefreshRate()&&m.getRefreshRate()<121)selected=m;
        WindowManager.LayoutParams lp=win.getAttributes();lp.layoutInDisplayCutoutMode=WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES;lp.preferredDisplayModeId=selected.getModeId();lp.preferredRefreshRate=Math.min(120,selected.getRefreshRate());win.setAttributes(lp);
        scrollRate(win.getDecorView());
    }
}
