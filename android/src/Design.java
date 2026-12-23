package io.github.lucaperullo.musyca;

import android.animation.ValueAnimator;
import android.content.res.Resources;
import android.graphics.*;
import android.graphics.drawable.*;
import android.os.Build;
import android.view.*;
import android.view.animation.PathInterpolator;
import java.util.*;

final class Design {
    static final PathInterpolator SHEET=new PathInterpolator(.23f,1,.32f,1);
    static final PathInterpolator EASE=new PathInterpolator(0,0,.58f,1);
    static final int SHAPE=0x26ff375f;
    static final int BASE=0xff0b0b0b;
    static final int[] HEIGHTS={2,4,7,5,9,6,3};
    static final float[][] HUES={{.96f,.07f},{.52f,.66f},{.72f,.92f},{.08f,.94f},{.48f,.55f},{.60f,.72f}};
    static final int[] PLAIN={0xff5c5c5c,0xff3d3d3d,0xff121212};
    static int hsv(float h,float s,float b){return Color.HSVToColor(new float[]{h*360,s,b});}
    static int[] fallback(Song s){
        if(s==null)return new int[]{UI.PINK,0xff5e5ce6,Color.BLACK};
        int index=0;
        for(byte v:s.key.getBytes(java.nio.charset.StandardCharsets.UTF_8))index=(index*31+(v&255))%HUES.length;
        float[] h=HUES[index];return new int[]{hsv(h[0],.76f,.99f),hsv(h[1],.73f,.89f),hsv(h[0],.55f,.18f)};
    }

    // Same weighted 16-bin hue histogram as the Swift artwork store.
    static int[] palette(Bitmap b,Song song){
        if(b==null)return fallback(song);
        Bitmap small=Bitmap.createScaledBitmap(b,12,12,true);
        float[] weights=new float[16],max=new float[16],hue=new float[16],sat=new float[16],sample=new float[3];
        int chromatic=0,above=0,best=0;
        for(int i=0;i<144;i++){
            Color.colorToHSV(small.getPixel(i%12,i/12),sample);
            if(sample[2]<=.10f)continue;
            above++;if(sample[1]<=.18f)continue;chromatic++;
            int bin=Math.round(sample[0]/360*16)%16;
            float w=(sample[1]+.12f)*sample[2];
            weights[bin]+=w;
            if(w>max[bin]){max[bin]=w;hue[bin]=sample[0]/360;sat[bin]=sample[1];}
            if(weights[bin]>weights[best])best=bin;
        }
        if(above==0)return fallback(song);
        if(chromatic<5)return new int[]{0xff6e6e6e,0xff4c4c4c,0xff141414};
        float contrast=weights[best]*.18f,other=(hue[best]+.94f)%1;
        for(int i=0;i<16;i++){
            int delta=Math.abs(i-best);
            if(Math.min(delta,16-delta)>1&&weights[i]>contrast){contrast=weights[i];other=i/16f;}
        }
        return new int[]{hsv(hue[best],Math.min(.82f,.15f+sat[best]*.78f),.68f),hsv(other,.66f,.50f),hsv(hue[best],.49f,.15f)};
    }

    static void continuous(View v,float radius,boolean topOnly){
        if(radius<=0)return;
        v.setOutlineProvider(new ViewOutlineProvider(){
            public void getOutline(View view,Outline out){
                int w=view.getWidth(),h=view.getHeight();if(w<=0||h<=0)return;
                if(Build.VERSION.SDK_INT<33){out.setRoundRect(0,0,w,h,radius);return;}
                Path p=new Path();float a=Math.min(Math.min(w,h)*.5f,radius*1.52866f);
                // Tangency and curvature approach the straight sides gradually.
                float u=a/1.52866f;
                p.moveTo(a,0);p.lineTo(w-a,0);
                p.cubicTo(w-u*1.08849f,0,w-u*.868407f,0,w-u*.669935f,.065496f*u);
                p.cubicTo(w-u*.372823f,u*.16906f,w-u*.16906f,u*.372823f,w-.065496f*u,.669935f*u);
                p.cubicTo(w,u*.868407f,w,u*1.08849f,w,a);
                if(topOnly){p.lineTo(w,h);p.lineTo(0,h);}
                else{
                    p.lineTo(w,h-a);p.cubicTo(w,h-u*1.08849f,w,h-u*.868407f,w-u*.065496f,h-u*.669935f);
                    p.cubicTo(w-u*.16906f,h-u*.372823f,w-u*.372823f,h-u*.16906f,w-u*.669935f,h-u*.065496f);
                    p.cubicTo(w-u*.868407f,h,w-u*1.08849f,h,w-a,h);p.lineTo(a,h);
                    p.cubicTo(u*1.08849f,h,u*.868407f,h,u*.669935f,h-u*.065496f);
                    p.cubicTo(u*.372823f,h-u*.16906f,u*.16906f,h-u*.372823f,u*.065496f,h-u*.669935f);
                    p.cubicTo(0,h-u*.868407f,0,h-u*1.08849f,0,h-a);
                }
                p.lineTo(0,a);p.cubicTo(0,u*1.08849f,0,u*.868407f,u*.065496f,u*.669935f);
                p.cubicTo(u*.16906f,u*.372823f,u*.372823f,u*.16906f,u*.669935f,u*.065496f);
                p.cubicTo(u*.868407f,0,u*1.08849f,0,a,0);p.close();out.setPath(p);
            }
        });
        v.setClipToOutline(true);
    }

    static int alpha(int c,int a){return (c&0xffffff)|(a<<24);}
    static Drawable wash(UI a,int[] colors,boolean full){
        int w=180,h=Math.max(200,Math.round(w*a.sh/(float)Math.max(a.sw,1)));
        Bitmap image=Bitmap.createBitmap(w,h,Bitmap.Config.ARGB_8888);
        Canvas c=new Canvas(image);Paint p=new Paint(3);p.setDither(true);
        if(full){
            p.setShader(new LinearGradient(0,0,w,h,colors,null,Shader.TileMode.CLAMP));c.drawPaint(p);
            p.setShader(new RadialGradient(w,h*.5f,w*.84f,alpha(colors[0],166),alpha(colors[0],0),Shader.TileMode.CLAMP));c.drawPaint(p);
            p.setShader(new LinearGradient(0,0,0,h,new int[]{0x14000000,0x47000000,0xa3000000},null,Shader.TileMode.CLAMP));
        }else{
            c.drawColor(BASE);
            p.setShader(new LinearGradient(0,0,0,h*.46f,alpha(colors[0],94),alpha(colors[0],0),Shader.TileMode.CLAMP));c.drawPaint(p);
            p.setShader(new RadialGradient(w,0,w*.82f,alpha(colors[1],54),alpha(colors[1],0),Shader.TileMode.CLAMP));
        }
        c.drawPaint(p);BitmapDrawable d=new BitmapDrawable(a.getResources(),image);d.setFilterBitmap(true);return d;
    }
    static void wash(UI a,Store db,View v,Song song,boolean full){
        if(!db.prefs.getBoolean("coverColours",true)){v.setBackground(wash(a,PLAIN,full));return;}
        Bitmap cached=song==null?null:Art.images.get(song.key);
        Drawable initial=wash(a,palette(cached,song),full);v.setBackground(initial);
        if(cached==null&&song!=null)Art.request(db,song,b->{
            if(v.getBackground()!=initial||a.isDestroyed())return;
            Drawable next=wash(a,palette(b,song),full);
            TransitionDrawable fade=new TransitionDrawable(new Drawable[]{initial,next});
            v.setBackground(fade);fade.startTransition(280);
        });
    }

    static Drawable sleeve(UI a,Song song){
        int[] cols=fallback(song);
        return new Drawable(){
            final Paint pen=new Paint(Paint.ANTI_ALIAS_FLAG);
            final int[] t=cols;
            final SweepGradient vinyl=new SweepGradient(.69f,.5f,new int[]{0xd6000000,0x66000000,0xd9000000,0x87000000,0xd6000000},null);
            final LinearGradient cover=new LinearGradient(0,0,1,1.35f,t,null,Shader.TileMode.CLAMP);
            final LinearGradient jacket=new LinearGradient(0,0,0,1,t[1],t[0],Shader.TileMode.CLAMP);
            public void draw(Canvas c){
                Rect b=getBounds();float size=b.width();if(size==0)return;
                c.save();c.translate(b.left,b.top);c.scale(size,size);
                pen.setStyle(Paint.Style.FILL);pen.setColor(Color.WHITE);pen.setShader(cover);c.drawRect(0,0,1,1,pen);
                pen.setShader(vinyl);c.save();c.rotate(-35,.69f,.5f);c.drawCircle(.69f,.5f,.435f,pen);c.restore();
                pen.setShader(null);pen.setStyle(Paint.Style.STROKE);pen.setColor(0x21ffffff);pen.setStrokeWidth(Math.max(.0016f,1f/size));
                boolean large=size>a.dp(100);
                for(int i=0;i<(large?21:7);i++)c.drawCircle(.69f,.5f,.426f-i*(large?.012f:.034f),pen);
                pen.setStyle(Paint.Style.FILL);pen.setColor(t[1]);c.drawCircle(.69f,.5f,.145f,pen);
                pen.setColor(0xc7000000);c.drawCircle(.69f,.5f,.025f,pen);
                pen.setColor(Color.WHITE);pen.setShader(jacket);c.drawRect(0,0,.41f,1,pen);pen.setShader(null);
                pen.setColor(0xe6ffffff);
                for(int i=0;i<7;i++){
                    float len=HEIGHTS[i]*.029f,x=.047f+i*.046f;
                    c.drawRoundRect(x,(1-len)*.5f,x+.026f,(1+len)*.5f,.02f,.02f,pen);
                }
                c.restore();
            }
            public int getOpacity(){return PixelFormat.OPAQUE;}
            public void setAlpha(int value){}
            public void setColorFilter(ColorFilter f){}
        };
    }
}
