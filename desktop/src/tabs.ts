import type { Tab } from "./app";
import type { IconName } from "./icons";

/** The pages. Narrow windows show the icons, others the names. */
export const tabs: { id: Tab; label: string; icon: IconName }[] = [
  { id: "library", label: "Library", icon: "queue" }, { id: "discover", label: "Discover", icon: "sparkles" },
  { id: "favourites", label: "Favourites", icon: "heart" }, { id: "search", label: "Search", icon: "search" },
];
