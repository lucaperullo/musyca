package io.github.lucaperullo.musyca;

import android.graphics.*;
import android.os.*;
import android.view.*;
import android.widget.*;
import java.util.*;

// A separate overlay above the player and settings. Only its 66 dp patch is filtered.
final class Alerts extends FrameLayout {
    final Main a;
    final RenderNode scene=new RenderNode("Scene under notification");
    final Optics.Body material;
    final LiquidRoot root;
    LinearLayout bubble;
    final Runnable timeout=this::hide;
    float start;
    Alerts(Main app,LiquidRoot source){
        super(app);a=app;root=source;addView(root);
        material=Optics.available?new Optics.Body(getResources().getDisplayMetrics().density):null;
    }
    boolean enabled(String category){return a.db!=null&&a.db.prefs.getBoolean(category,true);}
    void hide(){
        removeCallbacks(timeout);
        LinearLayout old=bubble;
        if(old==null)return;
        if(a.settingsPanel!=null)a.settingsPanel.banner(false);
        old.animate().alpha(0).translationY(-old.getHeight()-a.dp(a.top+12))
            .setDuration(180).withEndAction(()->{removeView(old);if(old==bubble)bubble=null;invalidate();})
            .setUpdateListener(v->invalidate()).start();
    }
    void show(String title,String detail,Song song,int icon,String action,Runnable run){
        if(!a.visible||a.isDestroyed())return;
        removeCallbacks(timeout);
        if(bubble!=null){bubble.animate().cancel();removeView(bubble);}
        LinearLayout b=a.box(true);bubble=b;
        boolean trouble=icon==R.drawable.ic_triangle_alert;
        // What explains itself may need two lines.
        boolean longer=(trouble||run!=null)&&!detail.isEmpty();
        FrameLayout.LayoutParams lp=new FrameLayout.LayoutParams(-1,longer?-2:a.dp(66),Gravity.TOP);
        int inset=a.settingsPanel!=null?a.settingsPanel.margin+10:Math.max(38,a.top+10);
        if(a.settingsPanel!=null)a.settingsPanel.banner(true);
        lp.setMargins(a.dp(16),a.dp(inset),a.dp(16),0);addView(b,lp);
        b.setBackground(UI.shape(material==null?0xf3313135:0x8c101016,a.dp(30),0x38ffffff));
        a.pad(b,12,longer?10:0);if(longer)b.setMinimumHeight(a.dp(66));
        if(song!=null)a.add(b,a.cover(song,12),42,42);
        else{
            ImageView badge=a.add(b,a.icon(icon,UI.WHITE,10),40,40);
            badge.setBackground(a.gradient(0xffff567b,UI.PINK,22));
        }
        a.gap(b,11);
        LinearLayout lines=a.add(b,a.box(false),0,-2);
        TextView t=a.add(lines,a.text(title,15,UI.WHITE,620),-1,-2);t.setMaxLines(detail.isEmpty()?2:1);
        if(!detail.isEmpty()){TextView more=a.add(lines,a.text(detail,13,0xc0ffffff,420),-1,longer?-2:20);if(longer){more.setSingleLine(false);more.setMaxLines(2);}}
        if(run==null)a.add(b,a.button("Dismiss",R.drawable.ic_x,0xaaffffff,10,this::hide),36,38);
        else{
            TextView next=a.add(b,a.tap(a.label(action,14,UI.WHITE),()->{hide();run.run();}),-2,36,6,0,0,0);
            next.setMinWidth(a.dp(70));next.setPadding(a.dp(12),0,a.dp(12),0);
            next.setBackground(UI.shape(0x24ffffff,a.dp(20),0x1affffff));
        }
        b.setOnTouchListener((v,e)->{
            switch(e.getActionMasked()){
                case 0:start=e.getRawY();removeCallbacks(timeout);break;
                case 2:v.setTranslationY(Math.min(0,e.getRawY()-start));invalidate();break;
                case 1:case 3:
                    if(v.getTranslationY() < -a.dp(18))hide();
                    else{b.animate().translationY(0).setDuration(170).setUpdateListener(k->invalidate()).start();postDelayed(timeout,2000);}
            }return true;
        });
        b.setTranslationY(-a.dp(100+a.top));b.setAlpha(.2f);
        b.animate().alpha(1).translationY(0).setDuration(390).setInterpolator(TabLens.spring(22,.74,.39)).setUpdateListener(v->invalidate()).start();
        b.setAccessibilityLiveRegion(ACCESSIBILITY_LIVE_REGION_POLITE);
        b.announceForAccessibility(title+" "+detail);
        postDelayed(timeout,run!=null?7000:trouble?4900:3100);
    }
    protected void dispatchDraw(Canvas canvas){
        if(bubble==null||material==null||!canvas.isHardwareAccelerated()||bubble.getWidth()==0){
            super.dispatchDraw(canvas);return;
        }
        scene.setPosition(0,0,getWidth(),getHeight());
        Canvas capture=scene.beginRecording();drawChild(capture,root,getDrawingTime());scene.endRecording();
        canvas.drawRenderNode(scene);
        int y=Math.round(bubble.getY());
        material.draw(canvas,scene,bubble.getLeft(),y,bubble.getWidth(),bubble.getHeight(),0,0);
        drawChild(canvas,bubble,getDrawingTime());
    }
}
