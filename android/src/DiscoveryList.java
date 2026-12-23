package io.github.lucaperullo.musyca;

import android.graphics.Color;
import android.graphics.drawable.ColorDrawable;
import android.view.*;
import android.widget.*;
import java.util.*;

// Keep the rows on screen mounted when a page arrives. ListView recycles
// off-screen containers instead of retaining a layout for the whole session.
final class DiscoveryList extends ListView {
    final Main app;
    final LinearLayout footer;
    final Rows rows=new Rows();
    final List<Song> shown=new ArrayList<>();
    boolean scheduled;

    DiscoveryList(Main owner,LinearLayout header){
        super(owner);
        app=owner;
        owner.scrollRate(this);
        setDivider(null);
        setSelector(new ColorDrawable(Color.TRANSPARENT));
        setVerticalScrollBarEnabled(false);
        setCacheColorHint(Color.TRANSPARENT);
        header.setPadding(header.getPaddingLeft(),header.getPaddingTop(),header.getPaddingRight(),0);
        addHeaderView(header,null,false);
        footer=owner.box(false);
        footer.setPadding(owner.dp(20),owner.dp(10),owner.dp(20),owner.dp(owner.bottom+(owner.player.song==null?112:186)));
        addFooterView(footer,null,false);
        for(Song song:app.suggestions)if(!app.db.hidden.contains(song.key))shown.add(song);
        setAdapter(rows);
        updateFooter();
        setOnScrollListener(new OnScrollListener(){
            public void onScrollStateChanged(AbsListView view,int state){}
            public void onScroll(AbsListView view,int first,int visible,int total){
                if(visible>0&&first+visible>=total-6)maybeLoad();
            }
        });
    }

    void maybeLoad(){
        if(scheduled||app.loading||shown.isEmpty()||!app.continuous()||!app.pageError.isEmpty())return;
        scheduled=true;
        post(()->{
            scheduled=false;
            if(isAttachedToWindow()&&app.feed==this&&app.visible&&app.tab==1&&!app.expanded
                &&getLastVisiblePosition()>=getCount()-7&&app.pageError.isEmpty()&&app.continuous())
                app.moreRadio();
        });
    }

    void append(List<Song> batch){
        shown.addAll(batch);
        updateFooter();
        rows.notifyDataSetChanged();
    }

    void updateFooter(){
        footer.removeAllViews();
        if(shown.isEmpty())return;
        if(!app.pageError.isEmpty()){
            TextView reason=app.add(footer,app.text(app.pageError,14,UI.GREY,440),-1,-2);
            reason.setSingleLine(false);
        }
        if(app.loading){
            app.add(footer,app.label("Finding more matches…",15,UI.GREY),-1,48);
        }else if(!app.continuous()||!app.pageError.isEmpty()){
            TextView button=app.add(footer,app.tap(app.label(
                app.pageError.isEmpty()?"Load more":"Try again",16,UI.WHITE),app::moreRadio),-1,48);
            button.setBackground(UI.shape(UI.SOFT,app.dp(24),0x38ffffff));
        }
    }

    final class Rows extends BaseAdapter {
        public int getCount(){return shown.size();}
        public Song getItem(int i){return shown.get(i);}
        public long getItemId(int i){return i;}
        public View getView(int i,View recycled,ViewGroup parent){
            LinearLayout container=recycled instanceof LinearLayout?(LinearLayout)recycled:app.box(false);
            Song song=getItem(i);
            if(container.getTag()!=song){
                container.removeAllViews();
                container.setTag(song);
                app.pad(container,20,0);
                app.songs(container,Collections.singletonList(song),false);
            }
            return container;
        }
    }
}
