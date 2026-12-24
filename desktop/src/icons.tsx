import {
  ArrowDown, ArrowDownToLine, ArrowUp, ArrowUpDown, AudioLines, Bell, Check, ChevronDown, ChevronLeft, ChevronRight, ChevronsUpDown, CircleArrowDown,
  Info, Keyboard, Palette,
  CircleCheck, Clock, FileText, HardDrive, Heart, List, ListFilter, ListMusic, Maximize2, MessageSquareQuote, MicVocal, Minus, Monitor, Moon,
  Network, Pencil, Plus, Repeat, Repeat1, RotateCw, Scale, Search, Settings, Share2, Shuffle, SkipForward, Sparkles, SquarePlus, TextSearch, Tv,
  ThumbsDown, ThumbsUp, Trash2, TriangleAlert, UserX, X, type LucideIcon,
} from "lucide-react";
import type { ReactNode } from "react";

/** Icons by what they mean. Outlines are Lucide's (ISC); the solid ones are drawn here to match
 * the iPhone app's. */
const outlines = {
  palette: Palette, keys: Keyboard, info: Info, add: Plus, alert: TriangleAlert, bell: Bell, bin: Trash2, check: Check, checked: CircleCheck, clock: Clock, close: X, computer: Monitor,
  disk: HardDrive, down: ChevronDown, updown: ChevronsUpDown, download: CircleArrowDown, edit: Pencil, filter: ListFilter, find: TextSearch, forward: ChevronRight,
  back: ChevronLeft, heart: Heart, law: Scale, allow: ThumbsUp, dislike: ThumbsDown, never: UserX, list: List, lyrics: MessageSquareQuote, mic: MicVocal, minus: Minus,
  moon: Moon, moveDown: ArrowDown, moveUp: ArrowUp, network: Network, next: SkipForward, expand: Maximize2, playlist: SquarePlus, queue: ListMusic,
  refresh: RotateCw, repeat: Repeat, repeatOne: Repeat1, save: ArrowDownToLine, search: Search, settings: Settings, share: Share2, shuffle: Shuffle,
  tv: Tv, sort: ArrowUpDown, sparkles: Sparkles, text: FileText, wave: AudioLines,
} satisfies Record<string, LucideIcon>;

const solid = (path: ReactNode, box = "0 0 24 24") => (size: number) => (
  <svg width={size} height={size} viewBox={box} fill="currentColor" stroke="currentColor" strokeWidth={1.6} strokeLinejoin="round" strokeLinecap="round" aria-hidden>{path}</svg>
);
const waves = (count: number) => [[14.6, 9.4, 14.6], [17.1, 7.2, 16.8], [19.6, 5, 19]].slice(0, count)
  .map(([x, a, b]) => <path key={x} d={`M${x} ${a}a${(b - a) * 0.72} ${(b - a) * 0.72} 0 0 1 0 ${b - a}`} fill="none" strokeWidth={1.5} />);
const drawn = {
  play: solid(<path d="M6.6 4.2v15.6L19.6 12z" />),
  pause: solid(<><rect x="6" y="4.6" width="3.6" height="14.8" rx=".7" /><rect x="14.4" y="4.6" width="3.6" height="14.8" rx=".7" /></>),
  rewind: solid(<path d="M11.6 6.7v10.6L2.6 12zM21.4 6.7v10.6l-9-5.3z" />),
  skip: solid(<path d="M12.4 6.7v10.6l9-5.3zM2.6 6.7v10.6l9-5.3z" />),
  heartFilled: solid(<path d="M12 20.4C6.4 16.3 2.9 13 2.9 8.9A4.7 4.7 0 0 1 7.6 4.1c1.8 0 3.4.9 4.4 2.5 1-1.6 2.6-2.5 4.4-2.5a4.7 4.7 0 0 1 4.7 4.8c0 4.1-3.5 7.4-9.1 11.5z" />),
  dislikeFilled: solid(<><path d="M3.4 3.6h2.9v10.8H3.4z" /><path d="M9 14l4 8a3 3 0 0 0 3-3.1l-.9-3.7h4.7a2 2 0 0 0 2-2.6l-2.3-7.7a2 2 0 0 0-1.9-1.4H9z" /></>),
  moonFilled: solid(<path d="M20.5 14.3A8.7 8.7 0 1 1 9.7 3.5a7 7 0 0 0 10.8 10.8z" />),
  more: solid(<><circle cx="4.6" cy="12" r="1.15" /><circle cx="12" cy="12" r="1.15" /><circle cx="19.4" cy="12" r="1.15" /></>),
  quiet: solid(<path d="M7 9.6h2.5L13.4 6v12l-3.9-3.6H7z" strokeWidth={1.2} />),
  loud: solid(<><path d="M3 9.6h2.5L9.4 6v12l-3.9-3.6H3z" strokeWidth={1.2} /><g transform="translate(-2)">{waves(3)}</g></>),
  speakers: solid(<>
    <path d="M3.5 6.5h5v11h-5z" opacity=".75" strokeWidth={1.2} />
    <rect x="10" y="3.8" width="10.6" height="16.4" rx="1.8" strokeWidth={1.2} />
    <g fill="var(--hole, #3b1d30)" stroke="none"><circle cx="15.3" cy="14.3" r="3.1" /><circle cx="15.3" cy="7.9" r="1.5" /></g>
    <circle cx="15.3" cy="14.3" r="1.2" stroke="none" />
  </>),
  addPlaylist: (size: number) => (
    <svg width={size} height={size} viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth={2.35} strokeLinecap="round" aria-hidden>
      <path d="M12.5 5.5h9M12.5 10h9M3 15h18.5M3 19.5h18.5" /><circle cx="5.9" cy="7" r="4.1" fill="currentColor" stroke="none" />
      <path d="M5.9 5.1v3.8M4 7h3.8" stroke="var(--hole, #3b1d30)" strokeWidth={1.5} />
    </svg>
  ),
  sliders: (size: number) => (
    <svg width={size} height={size} viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth={1.7} strokeLinecap="round" aria-hidden>
      <path d="M2.5 6h11.2M18.3 6h3.2M2.5 12h3.2M10.3 12h11.2M2.5 18h11.2M18.3 18h3.2" /><circle cx="16" cy="6" r="2.1" /><circle cx="8" cy="12" r="2.1" /><circle cx="16" cy="18" r="2.1" />
    </svg>
  ),
  diagonal: (size: number) => (
    <svg width={size} height={size} viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth={2.3} strokeLinecap="round" strokeLinejoin="round" aria-hidden>
      <path d="M4 10V4h6M4.4 4.4l6 6M20 14v6h-6M19.6 19.6l-6-6" />
    </svg>
  ),
  addFilled: solid(<><circle cx="12" cy="12" r="9" /><path d="M12 7.8v8.4M7.8 12h8.4" stroke="var(--hole, #1b0b15)" strokeWidth={2} /></>),
  closeFilled: solid(<><circle cx="12" cy="12" r="9" /><path d="M9 9l6 6M15 9l-6 6" stroke="var(--hole, #1b0b15)" strokeWidth={2} /></>),
  checkFilled: solid(<><circle cx="12" cy="12" r="9" /><path d="M8 12.3l2.8 2.8L16 9.5" fill="none" stroke="var(--hole, #1b0b15)" strokeWidth={2} /></>),
  savedFilled: solid(<><circle cx="12" cy="12" r="9" /><path d="M12 7.5v8.6M8.5 12.9l3.5 3.5 3.5-3.5" fill="none" stroke="var(--hole, #1b0b15)" strokeWidth={2} /></>),
};
export type IconName = keyof typeof outlines | keyof typeof drawn;

export function Icon({ name, size = 18, weight = 2 }: { name: IconName; size?: number; weight?: number }) {
  if (name in drawn) return drawn[name as keyof typeof drawn](size);
  const Outline = outlines[name as keyof typeof outlines];
  return <Outline size={size} strokeWidth={weight} aria-hidden />;
}
