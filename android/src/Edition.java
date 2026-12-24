package io.github.lucaperullo.musyca;

final class Edition {
    static final String NAME="Musyca",HOME="Home server";
    static final boolean KNOWS_HOME=false;
    static final String[] ABOUT={
        "Free software under the GNU General Public License, version 3. Playback is built on YMusic V4 by the YMusic authors.",
        "Musyca is not made or approved by YouTube or Google. Songs from Search are streamed from YouTube as a guest, never saved, and YouTube’s terms apply to you when you use it.",
    };
    static final String[][] LINKS={{"Source code","https://github.com/lucaperullo/musyca"},{"YMusic V4","https://github.com/ymusic-io/YMusicV4"},{"LRCLIB","https://lrclib.net"}};
    static final String LYRICS="Sends the song’s title and artist to LRCLIB, and nothing else";
    static final String UPDATES="https://api.github.com/repos/lucaperullo/musyca/releases/latest",PACKAGE="Musyca-android.apk";
    private Edition(){}
}
