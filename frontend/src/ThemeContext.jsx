import React, { createContext, useContext, useEffect, useState, useCallback } from "react";

const STORAGE_KEY = "app_theme";

const readStoredTheme = () => {
  try {
    const v = localStorage.getItem(STORAGE_KEY);
    return v === "dark" ? "dark" : "light";
  } catch {
    return "light";
  }
};

const applyTheme = (theme) => {
  const root = document.documentElement;
  root.dataset.theme = theme;
  root.classList.toggle("dark", theme === "dark");
};

// Colours used by ECharts (JS options cannot read CSS variables).
const CHART_THEMES = {
  light: {
    axisLine: "#CBD5E1",
    splitLine: "rgba(15,23,42,0.08)",
    pointerLine: "rgba(15,23,42,0.12)",
    tooltipBg: "#FFFFFF",
    tooltipText: "#0F172A",
    tooltipHead: "#64748B",
    tooltipSub: "#64748B",
    tooltipBorder: "#E2E8F0",
    tooltipShadow: "0 8px 24px rgba(15,23,42,0.15)",
    axisText: "#475569",
    legendText: "#475569",
    strongText: "#0F172A",
    mutedText: "#64748B",
    labelLine: "#CBD5E1",
    otherSlice: "#94A3B8",
    btnBorder: "rgba(15,23,42,0.18)",
    btnBg: "rgba(15,23,42,0.04)",
    zoomBorder: "rgba(15,23,42,0.10)",
    zoomBg: "rgba(15,23,42,0.03)",
    zoomText: "#64748B",
    gaugeTrack: "rgba(15,23,42,0.06)",
    cardBg: "#FFFFFF",
    cardBorder: "#D5DDE8",
    cardBorderFiltered: "#E0E6EE",
    cardShadow: "0 2px 10px rgba(15,23,42,0.10)",
    cardTitle: "#0F172A",
    emptyTitle: "#334155",
    danger: "#DC2626",
    pageBg: "#F3F6FA",
  },
  dark: {
    axisLine: "#2d3748",
    splitLine: "rgba(255,255,255,0.05)",
    pointerLine: "rgba(255,255,255,0.08)",
    tooltipBg: "#12151f",
    tooltipText: "#e2e8f0",
    tooltipHead: "#64748b",
    tooltipSub: "#94a3b8",
    tooltipBorder: "rgba(255,255,255,0.08)",
    tooltipShadow: "0 12px 40px rgba(0,0,0,0.7)",
    axisText: "#8b9ab0",
    legendText: "#8b9ab0",
    strongText: "#e2e8f0",
    mutedText: "#475569",
    labelLine: "#334155",
    otherSlice: "#4a5568",
    btnBorder: "rgba(255,255,255,0.18)",
    btnBg: "rgba(255,255,255,0.04)",
    zoomBorder: "rgba(255,255,255,0.08)",
    zoomBg: "rgba(255,255,255,0.03)",
    zoomText: "#64748b",
    gaugeTrack: "rgba(255,255,255,0.02)",
    cardBg: "#1e2129",
    cardBorder: "rgba(255,255,255,0.065)",
    cardBorderFiltered: "rgba(255,255,255,0.04)",
    cardShadow: "0 4px 24px rgba(0,0,0,0.35)",
    cardTitle: "#cbd5e1",
    emptyTitle: "#cbd5e1",
    danger: "#f87171",
    pageBg: "#0D1117",
  },
};

export const chartTheme = (theme) => CHART_THEMES[theme] || CHART_THEMES.light;

const ThemeContext = createContext({
  theme: "light",
  toggleTheme: () => {},
});

export function ThemeProvider({ children }) {
  const [theme, setTheme] = useState(readStoredTheme);

  useEffect(() => {
    applyTheme(theme);
    try {
      localStorage.setItem(STORAGE_KEY, theme);
    } catch {
      /* storage unavailable – theme still works for this session */
    }
  }, [theme]);

  const toggleTheme = useCallback(
    () => setTheme((t) => (t === "dark" ? "light" : "dark")),
    []
  );

  return (
    <ThemeContext.Provider value={{ theme, toggleTheme }}>
      {children}
    </ThemeContext.Provider>
  );
}

export const useTheme = () => useContext(ThemeContext);
