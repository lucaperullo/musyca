package io.github.lucaperullo.musyca;

import android.content.Context;
import android.graphics.*;
import android.view.*;
import android.widget.*;

class Glass extends FrameLayout {
    View page,dock;
    final RenderNode scene=new RenderNode("Page");
    final RenderNode glass=new RenderNode("Glass over page");
    final RenderNode labels=new RenderNode("Navigation ink");
    Optics.Body bar;
    Optics.Lens tabLens;
    final float density;
    Glass(Context c){
        super(c);setClipChildren(false);density=getResources().getDisplayMetrics().density;
        Optics.initialize(c);
        if(Optics.available){bar=new Optics.Body(density);tabLens=new Optics.Lens(density,true);}
    }
    void install(View content,View controls){
        removeAllViews();page=content;dock=controls;addView(content);addView(controls);
        if(!Optics.available)controls.setBackground(Main.shape(0xf02a2a2d,1000,0x33ffffff));
    }
    protected void dispatchDraw(Canvas canvas){
        if(!Optics.available||page==null||dock==null||!canvas.isHardwareAccelerated()||dock.getWidth()==0){
            super.dispatchDraw(canvas);return;
        }
        LinearLayout stack=(LinearLayout)dock;
        TabLens tabs=(TabLens)stack.getChildAt(stack.getChildCount()-1);
        int x=dock.getLeft(),y=dock.getTop(),w=dock.getWidth(),ty=y+tabs.getTop();
        float lift=tabs.lift;
        scene.setPosition(0,0,getWidth(),getHeight());
        Canvas capture=scene.beginRecording();
        drawChild(capture,page,getDrawingTime());scene.endRecording();
        glass.setPosition(0,0,getWidth(),getHeight());
        Canvas backdrop=glass.beginRecording();backdrop.drawRenderNode(scene);
        bar.draw(backdrop,scene,x,y,w,dock.getHeight(),tabs.getTop(),lift);glass.endRecording();
        canvas.drawRenderNode(glass);
        if(lift<.006f){drawChild(canvas,dock,getDrawingTime());return;}
        labels.setPosition(0,0,getWidth(),getHeight());
        Canvas ink=labels.beginRecording();drawChild(ink,dock,getDrawingTime());labels.endRecording();
        canvas.drawRenderNode(labels);
        float cx=x+tabs.getPaddingLeft()+tabs.cell()*(tabs.center+.5f);
        float rx=tabs.halfWidth(),ry=tabs.halfHeight();
        tabLens.draw(canvas,glass,labels,cx,ty+tabs.getHeight()*.5f,rx,ry,lift);
    }
}
