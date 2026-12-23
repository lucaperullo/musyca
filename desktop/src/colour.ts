import { artwork, type Track } from "./model";

/** Three colours taken from a picture, by the same steps as the phone apps: the strongest hue, the best
 * contrast to it, and a deep shade. */
export type Palette = { top: string; side: string; bottom: string };

/** `h` from 0 to 1, saturation and brightness as in HSB. */
function hsb(h: number, s: number, b: number) {
  const f = (n: number) => { const k = (n + h * 6) % 6; return Math.round(255 * (b - b * s * Math.max(0, Math.min(k, 4 - k, 1)))); };
  return `rgb(${f(5)} ${f(3)} ${f(1)})`;
}
const grey = (white: number) => `rgb(${[white, white, white].map((it) => Math.round(it * 255)).join(" ")})`;

const pairs = [[0.96, 0.07], [0.52, 0.66], [0.72, 0.92], [0.08, 0.94], [0.48, 0.55], [0.6, 0.72]];
export function plain(key: string): Palette {
  const [h, second] = pairs[[...new TextEncoder().encode(key)].reduce((sum, byte) => (sum * 31 + byte) % pairs.length, 0)];
  return { top: hsb(h, 0.76, 0.99), side: hsb(second, 0.73, 0.89), bottom: hsb(h, 0.55, 0.18) };
}

const known = new Map<string, Promise<Palette>>();
export function palette(track: Track): Promise<Palette> {
  const address = artwork(track);
  if (!address) return Promise.resolve(plain(track.key));
  let found = known.get(address);
  if (!found) {
    if (known.size > 300) known.clear();
    found = read(address).then((colours) => colours ?? plain(track.key)).catch(() => plain(track.key));
    known.set(address, found);
  }
  return found;
}

async function read(address: string): Promise<Palette | null> {
  const image = new Image();
  image.crossOrigin = "anonymous";
  image.src = address;
  await image.decode();
  const size = 12, canvas = new OffscreenCanvas(size, size), ctx = canvas.getContext("2d", { willReadFrequently: true })!;
  ctx.imageSmoothingQuality = "high";
  ctx.drawImage(image, 0, 0, size, size);
  const { data } = ctx.getImageData(0, 0, size, size), samples: { h: number; s: number; weight: number }[] = [];
  for (let i = 0; i < data.length; i += 4) {
    const [r, g, bl] = [data[i] / 255, data[i + 1] / 255, data[i + 2] / 255], b = Math.max(r, g, bl), c = b - Math.min(r, g, bl), s = b ? c / b : 0;
    const h = c ? ((b === r ? (g - bl) / c + 6 : b === g ? (bl - r) / c + 2 : (r - g) / c + 4) % 6) / 6 : 0;
    if (b > 0.1) samples.push({ h, s, weight: (s + 0.12) * b });
  }
  if (!samples.length) return null;
  const coloured = samples.filter((it) => it.s > 0.18);
  if (coloured.length < 5) return { top: grey(0.43), side: grey(0.3), bottom: grey(0.08) };
  const bins = Map.groupBy(coloured, (it) => Math.round(it.h * 16) % 16);
  const weights = [...bins].map(([bin, items]) => ({ bin, weight: items.reduce((sum, it) => sum + it.weight, 0) })).sort((a, b) => b.weight - a.weight);
  const strongest = weights[0], first = bins.get(strongest.bin)!.reduce((best, it) => (it.weight > best.weight ? it : best));
  const contrast = weights.find(({ bin, weight }) => {
    const apart = Math.abs(bin - strongest.bin);
    return Math.min(apart, 16 - apart) > 1 && weight > strongest.weight * 0.18;
  });
  return {
    top: hsb(first.h, Math.min(0.82, first.s * 0.78 + 0.15), 0.68), side: hsb(contrast ? contrast.bin / 16 : (first.h + 0.94) % 1, 0.66, 0.5), bottom: hsb(first.h, 0.49, 0.15),
  };
}
