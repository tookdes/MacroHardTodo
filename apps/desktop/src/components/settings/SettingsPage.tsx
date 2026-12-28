import { useEffect, useRef, useState, type ReactNode } from "react";
import { createPortal } from "react-dom";
import { open, save } from "@tauri-apps/plugin-dialog";
import { disable, enable, isEnabled } from "@tauri-apps/plugin-autostart";
import { openUrl } from "@tauri-apps/plugin-opener";
import { api, type GlobalShortcuts } from "../../adapter/api";
import { readShortcut, recordedShortcutEvent, shortcutDecision } from "./shortcutRecording";
import { useI18n } from "../../hooks/useI18n";
import {
  activeLists,
  createDesktopWidgetInstance,
  createLogger,
  desktopWidgetListViewOptions,
  displayListName,
  formatLogError,
  getAgentBridgeReadiness,
  getWeekStartOptions,
  listAccentColor,
  normalizeDesktopWidgetInstances,
  profileDisplay,
  removeDesktopWidgetInstance,
  resolveProfile,
  todayISO,
  updateDesktopWidgetInstance,
  type AppBadgeMode,
  type DesktopWidgetInstance,
  type DesktopWidgetListViewKey,
  type DesktopWidgetType,
  type LanguageSetting,
  type MessageKey,
  type MyDayRolloverMode,
  type ToggleableSmartViewId,
  type WeekStartsOnSetting,
} from "@macrohard-todo/core";
import { useStore } from "../../store/useStore";
import { useAvatar } from "../../hooks/useAvatar";
import { assetUrl } from "../../theme/themes";
import { Modal } from "../dialogs/Modal";
import { UpdateDialog } from "../dialogs/UpdateDialog";
import { ToggleSwitch } from "../ui/ToggleSwitch";
import {
  checkForDesktopUpdate,
  type DesktopUpdateCheckResult,
} from "../../utils/updater";
import { playCompletionChime } from "../../utils/sound";
import {
  AllIcon,
  BackIcon,
  BellIcon,
  BotIcon,
  CalendarDaysIcon,
  CalendarIcon,
  CalendarRangeIcon,
  CalendarTodayIcon,
  ChevronDownIcon,
  ChevronRightIcon,
  ClockIcon,
  CloseIcon,
  CloudIcon,
  CompletedIcon,
  CopyIcon,
  DownloadIcon,
  EditIcon,
  FolderIcon,
  InfoIcon,
  LightbulbIcon,
  ListIcon,
  OpenIcon,
  PinIcon,
  PlusIcon,
  RefreshIcon,
  SlidersIcon,
  SparklesIcon,
  StarFilledIcon,
  StarOutlineIcon,
  SunIcon,
  SunriseIcon,
  TrashIcon,
  UploadIcon,
} from "../ui/icons";
import {
  consumeWidgetSettingsFocus,
  subscribeWidgetSettingsFocus,
} from "./widgetSettingsFocus";
import { applyWidgetEdit, selectedWidgetSources, type WidgetEdit } from "./widgetSettings";

const widgetLog = createLogger("desktop.widgetSettings");
const shortcutLog = createLogger("desktop.shortcuts");

type DataDirStatus =
  | { state: "loading" }
  | { state: "ready"; path: string }
  | { state: "unavailable" };

type SettingsTab =
  | "general"
  | "views"
  | "widget"
  | "notifications"
  | "syncData"
  | "about";

const SETTINGS_NAV: readonly {
  id: SettingsTab;
  labelKey: MessageKey;
  Icon: typeof SlidersIcon;
}[] = [
  { id: "general", labelKey: "settings.section.general", Icon: SlidersIcon },
  { id: "views", labelKey: "settings.section.views", Icon: SunIcon },
  { id: "widget", labelKey: "widget.title", Icon: PinIcon },
  {
    id: "notifications",
    labelKey: "settings.section.notifications",
    Icon: BellIcon,
  },
  { id: "syncData", labelKey: "settings.section.syncData", Icon: CloudIcon },
  { id: "about", labelKey: "settings.section.about", Icon: InfoIcon },
];

const SMART_LIST_SETTINGS: {
  id: ToggleableSmartViewId;
  labelKey: MessageKey;
  Icon: typeof StarOutlineIcon;
  color: string;
}[] = [
  {
    id: "tomorrow",
    labelKey: "view.tomorrow",
    Icon: SunriseIcon,
    color: "var(--accent)",
  },
  {
    id: "important",
    labelKey: "view.important",
    Icon: StarOutlineIcon,
    color: "var(--text-secondary)",
  },
  {
    id: "planned",
    labelKey: "view.planned",
    Icon: CalendarIcon,
    color: "var(--text-secondary)",
  },
  {
    id: "completed",
    labelKey: "view.completed",
    Icon: CompletedIcon,
    color: "var(--smart-red)",
  },
  {
    id: "all",
    labelKey: "view.all",
    Icon: AllIcon,
    color: "var(--smart-red)",
  },
];

const THEME_OPTIONS: readonly {
  value: "light" | "dark" | "system";
  labelKey: MessageKey;
}[] = [
  { value: "light", labelKey: "theme.light" },
  { value: "dark", labelKey: "theme.dark" },
  { value: "system", labelKey: "theme.system" },
];

const LANGUAGE_OPTIONS: readonly {
  value: LanguageSetting;
  labelKey: MessageKey;
}[] = [
  { value: "system", labelKey: "language.system" },
  { value: "en", labelKey: "language.en" },
  { value: "zh-CN", labelKey: "language.zhCN" },
];

const APP_BADGE_OPTIONS: readonly {
  value: AppBadgeMode;
  labelKey: MessageKey;
}[] = [
  { value: "off", labelKey: "notifications.badgeOff" },
  { value: "myday", labelKey: "notifications.badgeMyDay" },
  { value: "overdue_and_today", labelKey: "notifications.badgeOverdueToday" },
];

const PURGE_DAY_PRESETS = [0, 7, 14, 30, 90, 180, 365] as const;
const APP_VERSION =
  typeof __APP_VERSION__ === "string" ? __APP_VERSION__ : "0.1.0";
const REPO_URL = "https://github.com/lei-ctyh/MacroHardTodo";
const CHANGELOG_URL = `${REPO_URL}/blob/master/CHANGELOG.md`;
const BUG_REPORT_URL = `${REPO_URL}/issues/new?template=bug_report.yml`;
const FEATURE_REQUEST_URL = `${REPO_URL}/issues/new?template=feature_request.yml`;

function WidgetPreview({ type }: { type: DesktopWidgetType }) {
  return (
    <div className={`widget-gallery-preview preview-${type}`} aria-hidden="true">
      {type === "month" ? (
        <div className="wgp-month">
          {Array.from({ length: 28 }, (_, i) => (
            <i key={i} className={i === 14 || i === 15 ? "on" : ""} />
          ))}
        </div>
      ) : type === "week" ? (
        <div className="wgp-week">
          {Array.from({ length: 7 }, (_, i) => (
            <span key={i}>
              <i className={i === 2 ? "on" : ""} />
              <b className={i === 1 ? "on" : ""} />
              <em className={i % 2 === 0 ? "on" : ""} />
            </span>
          ))}
        </div>
      ) : (
        <div className="wgp-rows">
          {[0, 1, 2].map((i) => (
            <span key={i}>
              <i className={type === "list" ? "circle" : i === 0 ? "dot event" : "dot"} />
              <b />
            </span>
          ))}
        </div>
      )}
    </div>
  );
}

export function SettingsPage() {
  const { locale, t } = useI18n();
  const db = useStore((s) => s.db);
  const view = useStore((s) => s.view);
  const setView = useStore((s) => s.setView);
  const closeSettings = useStore((s) => s.closeSettings);
  const openDialog = useStore((s) => s.openDialog);
  const updateSettings = useStore((s) => s.updateSettings);
  const updateProfile = useStore((s) => s.updateProfile);
  const exportJson = useStore((s) => s.exportJson);
  const importJson = useStore((s) => s.importJson);
  const exportCsv = useStore((s) => s.exportCsv);
  const importCsv = useStore((s) => s.importCsv);
  const syncNow = useStore((s) => s.syncNow);
  const sync = useStore((s) => s.sync);
  const {
    avatarUrl,
    hasCustomAvatar,
    pickAvatar,
    clearAvatar,
    onAvatarError,
  } = useAvatar();

  const [activeTab, setActiveTab] = useState<SettingsTab>("general");
  const [editingWidgetId, setEditingWidgetId] = useState<string | null>(null);
  const [dataDirStatus, setDataDirStatus] = useState<DataDirStatus>({
    state: "loading",
  });
  const [autostart, setAutostart] = useState(false);
  const [shortcuts, setShortcuts] = useState<GlobalShortcuts | null>(null);
  const [savingShortcut, setSavingShortcut] = useState(false);
  const [shortcutError, setShortcutError] = useState(false);

  async function changeShortcut(action: keyof GlobalShortcuts, key: string) {
    setSavingShortcut(true);
    setShortcutError(false);
    try {
      const result = await api.setShortcut(action, key);
      setShortcuts(result);
      setShortcutError(result.unavailable);
    } catch (err) {
      shortcutLog.warn("Failed to change global shortcut", { error: String(err) });
      setShortcutError(true);
    } finally {
      setSavingShortcut(false);
    }
  }
  const [busy, setBusy] = useState<string | null>(null);
  const [copiedPath, setCopiedPath] = useState(false);
  const [copiedAbout, setCopiedAbout] = useState(false);
  const [starBannerVisible, setStarBannerVisible] = useState(true);
  const [editingProfile, setEditingProfile] = useState(false);
  const [nameDraft, setNameDraft] = useState("");
  const [subtitleDraft, setSubtitleDraft] = useState("");
  const [message, setMessage] = useState<
    { kind: "ok" | "err" | "info"; text: string } | null
  >(null);
  const [updateChecking, setUpdateChecking] = useState(false);
  const [updateStatus, setUpdateStatus] = useState<
    { kind: "ok" | "err" | "available"; text: string } | null
  >(null);
  const [updateInfo, setUpdateInfo] = useState<DesktopUpdateCheckResult | null>(
    null,
  );
  const [updateDialogOpen, setUpdateDialogOpen] = useState(false);
  const [prereleaseUnlocked, setPrereleaseUnlocked] = useState(false);
  const versionTapRef = useRef<{ count: number; lastAt: number }>({
    count: 0,
    lastAt: 0,
  });

  const handleVersionTap = () => {
    const now = Date.now();
    const state = versionTapRef.current;
    state.count = now - state.lastAt <= 2000 ? state.count + 1 : 1;
    state.lastAt = now;
    if (state.count >= 5) {
      state.count = 0;
      if (!prereleaseUnlocked) {
        setPrereleaseUnlocked(true);
        setUpdateStatus({
          kind: "ok",
          text: t("settings.prereleaseUnlocked"),
        });
      }
    }
  };

  useEffect(() => {
    let alive = true;
    api
      .dataDir()
      .then((path) => {
        if (!alive) return;
        setDataDirStatus(
          path ? { state: "ready", path } : { state: "unavailable" },
        );
      })
      .catch(() => {
        if (alive) setDataDirStatus({ state: "unavailable" });
      });
    api.getShortcuts()
      .then((keys) => {
        if (!alive) return;
        setShortcuts(keys);
        setShortcutError(keys.unavailable);
      })
      .catch((err) => {
        shortcutLog.warn("Failed to read global shortcuts", { error: String(err) });
        if (alive) setShortcutError(true);
      });
    isEnabled()
      .then((enabled) => {
        if (alive) setAutostart(enabled);
      })
      .catch(() => {
        if (alive) setAutostart(false);
      });
    return () => {
      alive = false;
    };
  }, []);

  const settings = db.settings;
  const rawProfile = resolveProfile(db);
  const profile = profileDisplay(db);
  const widgetInstances = normalizeDesktopWidgetInstances(
    settings.desktopWidgets,
    settings.desktopWidget,
  );

  const widgetWindowOptions = (instance: DesktopWidgetInstance) => ({
    x: instance.x,
    y: instance.y,
    width: instance.width,
    height: instance.height,
    pinMode: instance.pinMode,
    locked: instance.locked,
    opacity: instance.opacity,
    clickThrough: instance.clickThrough,
  });

  const addWidgetInstance = (type: DesktopWidgetType) => {
    const created = createDesktopWidgetInstance(type, {
      existingIds: widgetInstances.map((item) => item.id),
      dateISO: todayISO(),
    });
    updateSettings({ desktopWidgets: [...widgetInstances, created] });
    void api
      .openWidgetWindow(created.id, widgetWindowOptions(created))
      .catch(() => {});
  };

  const toggleWidgetInstance = (
    instance: DesktopWidgetInstance,
    enabled: boolean,
  ) => {
    const next = updateDesktopWidgetInstance(widgetInstances, instance.id, {
      enabled,
    });
    updateSettings({ desktopWidgets: next });
    if (enabled) {
      const updated = next.find((item) => item.id === instance.id) ?? instance;
      void api
        .openWidgetWindow(updated.id, widgetWindowOptions(updated))
        .catch(() => {});
    } else {
      void api.closeWidgetWindow(instance.id).catch(() => {});
    }
  };

  const removeWidgetInstance = (instance: DesktopWidgetInstance) => {
    if (editingWidgetId === instance.id) {
      setEditingWidgetId(null);
    }
    updateSettings({
      desktopWidgets: removeDesktopWidgetInstance(widgetInstances, instance.id),
    });
    if (instance.enabled) {
      void api.closeWidgetWindow(instance.id).catch(() => {});
    }
  };

  const widgetTypeOptions: DesktopWidgetType[] = [
    "day",
    "week",
    "month",
    "list",
  ];
  const widgetTypeLabel = (type: DesktopWidgetType): string =>
    type === "day"
      ? t("widget.typeDay")
      : type === "week"
        ? t("widget.typeWeek")
        : type === "month"
          ? t("widget.typeMonth")
          : t("widget.typeList");
  const widgetTypeIcon = (type: DesktopWidgetType): ReactNode =>
    type === "day" ? (
      <CalendarTodayIcon size={16} strokeWidth={1.6} />
    ) : type === "week" ? (
      <CalendarRangeIcon size={16} strokeWidth={1.6} />
    ) : type === "month" ? (
      <CalendarDaysIcon size={16} strokeWidth={1.6} />
    ) : (
      <ListIcon size={16} strokeWidth={1.6} />
    );

  const widgetSources = activeLists(db);
  const widgetViewOptions = desktopWidgetListViewOptions(db, locale);
  const layerLabel = (mode: DesktopWidgetInstance["pinMode"]) =>
    t(mode === "top" ? "widget.pinTopShort" : "widget.pinBottomShort");
  const widgetUiDark = document.documentElement.dataset.theme === "dark";

  const editingWidget = widgetInstances.find((item) => item.id === editingWidgetId);
  const selectedSources = editingWidget
    ? selectedWidgetSources(editingWidget, widgetSources.map((list) => list.id))
    : [];
  const editWidget = (edit: WidgetEdit) => {
    if (!editingWidgetId) return;
    const options = applyWidgetEdit(useStore.getState(), editingWidgetId, edit);
    if (options) {
      void api
        .setWidgetWindowOptions(editingWidgetId, options)
        .catch((error) => widgetLog.warn("Failed to apply window options", {
          error: formatLogError(error),
        }));
    }
  };

  useEffect(() => {
    const focus = (instanceId: string) => {
      setActiveTab("widget");
      const st = useStore.getState();
      const list = normalizeDesktopWidgetInstances(
        st.db.settings.desktopWidgets,
        st.db.settings.desktopWidget,
      );
      const target = list.find((item) => item.id === instanceId);
      if (!target) return;
      setEditingWidgetId(instanceId);
      window.setTimeout(() => {
        document
          .querySelector(`[data-widget-instance="${instanceId}"]`)
          ?.scrollIntoView({ block: "nearest", behavior: "smooth" });
      }, 60);
    };
    const pending = consumeWidgetSettingsFocus();
    if (pending) focus(pending);
    return subscribeWidgetSettingsFocus(focus);
  }, []);

  const startEditProfile = () => {
    setNameDraft(rawProfile.name ?? "");
    setSubtitleDraft(rawProfile.subtitle ?? "");
    setEditingProfile(true);
  };

  const saveProfile = () => {
    updateProfile({
      name: nameDraft.trim() || undefined,
      subtitle: subtitleDraft.trim() || undefined,
    });
    setEditingProfile(false);
  };

  const toggleAutostart = async (next: boolean) => {
    try {
      if (next) await enable();
      else await disable();
      setAutostart(await isEnabled());
    } catch (err) {
      setMessage({
        kind: "err",
        text: t("settings.autostartFailed", { err: String(err) }),
      });
    }
  };

  const toggleSmartList = (id: ToggleableSmartViewId, visible: boolean) => {
    updateSettings({
      smartListVisibility: {
        ...settings.smartListVisibility,
        [id]: visible,
      },
    });
    if (!visible && view.type === "smart" && view.id === id) {
      setView({ type: "smart", id: "myday" });
    }
  };

  const copyDataDir = async () => {
    if (dataDirStatus.state !== "ready") return;
    try {
      await navigator.clipboard.writeText(dataDirStatus.path);
      setCopiedPath(true);
      setTimeout(() => setCopiedPath(false), 1800);
    } catch {
      setMessage({ kind: "err", text: t("settings.copyPathFailed") });
    }
  };

  const handleCheckUpdate = async () => {
    if (updateChecking) return;
    setUpdateChecking(true);
    setUpdateStatus(null);
    try {
      const res = await checkForDesktopUpdate(
        Boolean(settings.includePrereleaseUpdates),
      );
      updateSettings({ lastUpdateCheckAt: Date.now() });
      if (res.hasUpdate) {
        setUpdateInfo(res);
        setUpdateStatus({
          kind: "available",
          text: t("updater.availableShort", { version: res.release.version }),
        });
        setUpdateDialogOpen(true);
      } else {
        setUpdateInfo(null);
        setUpdateStatus({
          kind: "ok",
          text: t("updater.upToDate", { version: res.currentVersion }),
        });
      }
    } catch (err) {
      setUpdateStatus({
        kind: "err",
        text: t("updater.checkFailed", { err: String(err) }),
      });
    } finally {
      setUpdateChecking(false);
    }
  };

  const openExternal = async (url: string) => {
    try {
      await openUrl(url);
    } catch {
      window.open(url, "_blank", "noopener,noreferrer");
    }
  };

  const copyAppInfo = async () => {
    try {
      await navigator.clipboard.writeText(
        `To Do v${APP_VERSION}\nDevice: ${db.deviceId}`,
      );
      setCopiedAbout(true);
      setTimeout(() => setCopiedAbout(false), 1800);
    } catch {
      setMessage({ kind: "err", text: t("settings.copyAboutFailed") });
    }
  };

  const doExportJson = async () => {
    try {
      const path = await save({
        defaultPath: "macrohard-todo-backup.json",
        filters: [{ name: "JSON", extensions: ["json"] }],
      });
      if (!path) return;
      setBusy("export-json");
      await exportJson(path);
      setMessage({ kind: "ok", text: t("settings.exportedJson") });
    } catch (err) {
      setMessage({
        kind: "err",
        text: t("settings.exportFailed", { err: String(err) }),
      });
    } finally {
      setBusy(null);
    }
  };

  const doImportJson = async () => {
    try {
      const path = await open({
        multiple: false,
        filters: [{ name: "JSON", extensions: ["json"] }],
      });
      if (typeof path !== "string") return;
      setBusy("import-json");
      await importJson(path);
      setMessage({ kind: "ok", text: t("settings.importedJson") });
    } catch (err) {
      setMessage({
        kind: "err",
        text: t("settings.importFailed", { err: String(err) }),
      });
    } finally {
      setBusy(null);
    }
  };

  const doExportCsv = async () => {
    try {
      const path = await save({
        defaultPath: "macrohard-todo.csv",
        filters: [{ name: "CSV", extensions: ["csv"] }],
      });
      if (!path) return;
      setBusy("export-csv");
      await exportCsv(path);
      setMessage({ kind: "ok", text: t("settings.exportedCsv") });
    } catch (err) {
      setMessage({
        kind: "err",
        text: t("settings.exportFailed", { err: String(err) }),
      });
    } finally {
      setBusy(null);
    }
  };

  const doImportCsv = async () => {
    try {
      const path = await open({
        multiple: false,
        filters: [{ name: "CSV", extensions: ["csv"] }],
      });
      if (typeof path !== "string") return;
      setBusy("import-csv");
      await importCsv(path);
      setMessage({ kind: "ok", text: t("settings.importedCsv") });
    } catch (err) {
      setMessage({
        kind: "err",
        text: t("settings.importFailed", { err: String(err) }),
      });
    } finally {
      setBusy(null);
    }
  };

  const hasWebdav = Boolean(settings.webdavUrl && settings.webdavUser);
  const agentReadiness = getAgentBridgeReadiness(settings);
  const agentSummary =
    agentReadiness.status === "ready"
      ? t("agentGuide.statusReady")
      : agentReadiness.status === "encrypted_unsupported"
        ? t("agentGuide.statusEncrypted")
        : t("agentGuide.statusNeedSync");
  const syncSummary = sync.running
    ? t("settings.syncing")
    : sync.error
      ? t("settings.syncFailed", { err: sync.error })
      : hasWebdav
        ? settings.lastSyncAt
          ? t("settings.lastSync", {
              time: new Date(settings.lastSyncAt).toLocaleString(locale),
            })
          : t("settings.notSyncedYet")
        : t("settings.notConfigured");

  const weekStartOptions = getWeekStartOptions(locale);
  const purgeOptions = PURGE_DAY_PRESETS.includes(
    settings.autoPurgeCompletedDays as (typeof PURGE_DAY_PRESETS)[number],
  )
    ? [...PURGE_DAY_PRESETS]
    : [...PURGE_DAY_PRESETS, settings.autoPurgeCompletedDays].sort(
        (a, b) => a - b,
      );

  const activeNavItem =
    SETTINGS_NAV.find((item) => item.id === activeTab) ?? SETTINGS_NAV[0];

  return (
    <div className="settings-page">
      <aside className="settings-sidebar" aria-label={t("settings.title")}>
        <div className="settings-sidebar-top">
          <button
            type="button"
            className="settings-back-btn"
            onClick={closeSettings}
            aria-label={t("common.back")}
            title={t("settings.backTitle")}
          >
            <BackIcon size={17} strokeWidth={1.75} />
          </button>
          <h1 className="settings-page-title">{t("settings.title")}</h1>
        </div>

        <button
          type="button"
          className="settings-profile-card"
          onClick={startEditProfile}
          title={t("settings.editProfileShort")}
        >
          <span
            className={`settings-avatar ${avatarUrl ? "has-photo" : "has-logo"}`}
          >
            <img
              src={avatarUrl ?? assetUrl("logo.png")}
              alt=""
              onError={avatarUrl ? onAvatarError : undefined}
            />
          </span>
          <span className="settings-profile-info">
            <span className="settings-profile-name">{profile.name}</span>
            {profile.subtitle ? (
              <span className="settings-profile-sub">{profile.subtitle}</span>
            ) : null}
          </span>
        </button>

        <nav className="settings-nav" role="tablist" aria-orientation="vertical">
          {SETTINGS_NAV.map(({ id, labelKey, Icon }) => {
            const active = activeTab === id;
            return (
              <button
                key={id}
                type="button"
                role="tab"
                aria-selected={active}
                className={`settings-nav-item ${active ? "active" : ""}`}
                onClick={() => setActiveTab(id)}
              >
                <Icon size={16} strokeWidth={1.6} />
                <span>{t(labelKey)}</span>
              </button>
            );
          })}
        </nav>
      </aside>

      <div className="settings-scroll">
        <div className="settings-content">
          <h2 className="settings-heading">{t(activeNavItem.labelKey)}</h2>

          {message ? (
            <div
              className={`status-line ${
                message.kind === "err" ? "error" : "info"
              }`}
            >
              {message.text}
            </div>
          ) : null}

          {activeTab === "general" ? (
            <>
              <SettingGroup title={t("settings.group.appearance")}>
                <SettingRow label={t("settings.section.theme")}>
                  <div
                    className="settings-segmented"
                    role="radiogroup"
                    aria-label={t("settings.section.theme")}
                  >
                    {THEME_OPTIONS.map((opt) => {
                      const selected = settings.theme === opt.value;
                      return (
                        <button
                          key={opt.value}
                          type="button"
                          role="radio"
                          aria-checked={selected}
                          className={`settings-seg-tab ${selected ? "active" : ""}`}
                          onClick={() => updateSettings({ theme: opt.value })}
                        >
                          {t(opt.labelKey)}
                        </button>
                      );
                    })}
                  </div>
                </SettingRow>
                <SettingRow
                  label={t("language.label")}
                  htmlFor="language-select"
                >
                  <select
                    id="language-select"
                    className="settings-select"
                    value={settings.language}
                    onChange={(e) =>
                      updateSettings({
                        language: e.target.value as LanguageSetting,
                      })
                    }
                  >
                    {LANGUAGE_OPTIONS.map((opt) => (
                      <option key={opt.value} value={opt.value}>
                        {t(opt.labelKey)}
                      </option>
                    ))}
                  </select>
                </SettingRow>
                <SettingRow
                  label={t("weekStart.label")}
                  htmlFor="week-start-select"
                >
                  <select
                    id="week-start-select"
                    className="settings-select"
                    value={String(settings.weekStartsOn)}
                    onChange={(e) => {
                      const raw = e.target.value;
                      const next: WeekStartsOnSetting =
                        raw === "system"
                          ? "system"
                          : (Number(raw) as Exclude<
                              WeekStartsOnSetting,
                              "system"
                            >);
                      updateSettings({ weekStartsOn: next });
                    }}
                  >
                    {weekStartOptions.map((opt) => (
                      <option key={String(opt.value)} value={String(opt.value)}>
                        {opt.label}
                      </option>
                    ))}
                  </select>
                </SettingRow>
              </SettingGroup>

              <SettingGroup title={t("settings.group.taskBehavior")}>
                <SettingToggleRow
                  label={t("settings.addTasksOnTop")}
                  checked={settings.addTasksOnTop}
                  onChange={(checked) =>
                    updateSettings({ addTasksOnTop: checked })
                  }
                />
                <SettingToggleRow
                  label={t("settings.moveStarredToTop")}
                  checked={settings.moveStarredToTop}
                  onChange={(checked) =>
                    updateSettings({ moveStarredToTop: checked })
                  }
                />
                <SettingToggleRow
                  label={t("settings.playCompletionSound")}
                  checked={settings.playCompletionSound}
                  onChange={(checked) => {
                    updateSettings({ playCompletionSound: checked });
                    if (checked) playCompletionChime();
                  }}
                />
                <SettingToggleRow
                  label={t("settings.confirmBeforeDelete")}
                  checked={settings.confirmBeforeDelete}
                  onChange={(checked) =>
                    updateSettings({ confirmBeforeDelete: checked })
                  }
                />
                <SettingToggleRow
                  label={t("settings.autostartSystem")}
                  checked={autostart}
                  onChange={(checked) => void toggleAutostart(checked)}
                />
              </SettingGroup>
              <SettingGroup title={t("settings.globalShortcuts")}>
                {(["quick", "widget"] as const).map((action) => (
                  <SettingRow
                    key={action}
                    htmlFor={`shortcut-${action}`}
                    label={t(action === "quick" ? "settings.shortcutQuick" : "settings.shortcutWidget")}
                  >
                    <ShortcutRecorder
                      id={`shortcut-${action}`}
                      disabled={!shortcuts || savingShortcut}
                      value={shortcuts?.[action] ?? ""}
                      other={shortcuts?.[action === "quick" ? "widget" : "quick"] ?? ""}
                      onChange={(key) => void changeShortcut(action, key)}
                    />
                  </SettingRow>
                ))}
                {shortcutError && <p role="alert">{t("settings.shortcutError")}</p>}
              </SettingGroup>
            </>
          ) : null}

          {activeTab === "views" ? (
            <>
              <SettingGroup title={t("settings.section.smartLists")}>
                {SMART_LIST_SETTINGS.map(({ id, labelKey, Icon, color }) => {
                  const checked = settings.smartListVisibility?.[id] !== false;
                  const label = t(labelKey);
                  return (
                    <SettingRow
                      key={id}
                      label={label}
                      icon={
                        <span style={{ color, display: "inline-flex" }}>
                          <Icon size={16} strokeWidth={1.5} />
                        </span>
                      }
                    >
                      <ToggleSwitch
                        checked={checked}
                        ariaLabel={t("settings.smartListToggleAria", { label })}
                        onChange={(next) => toggleSmartList(id, next)}
                      />
                    </SettingRow>
                  );
                })}
                <SettingToggleRow
                  label={t("settings.autoHideEmptySmartLists")}
                  checked={settings.autoHideEmptySmartLists}
                  onChange={(checked) =>
                    updateSettings({ autoHideEmptySmartLists: checked })
                  }
                />
              </SettingGroup>

              <SettingGroup title={t("settings.section.features")}>
                <SettingToggleRow
                  label={t("settings.feature.calendar")}
                  checked={settings.smartListVisibility?.calendar !== false}
                  onChange={(checked) => toggleSmartList("calendar", checked)}
                />
                <SettingToggleRow
                  label={t("settings.feature.events")}
                  checked={settings.eventsEnabled !== false}
                  onChange={(checked) =>
                    updateSettings({ eventsEnabled: checked })
                  }
                />
                <SettingToggleRow
                  label={t("settings.feature.timeblocks")}
                  checked={settings.timeblocksEnabled !== false}
                  onChange={(checked) =>
                    updateSettings({ timeblocksEnabled: checked })
                  }
                />
                <SettingToggleRow
                  label={t("settings.feature.listAccentDots")}
                  checked={settings.showListAccentDots !== false}
                  onChange={(checked) =>
                    updateSettings({ showListAccentDots: checked })
                  }
                />
              </SettingGroup>

              <SettingGroup title={t("settings.group.myDayRules")}>
                <SettingToggleRow
                  label={t("settings.showDueTodayInMyDay")}
                  checked={settings.showDueTodayInMyDay}
                  onChange={(checked) =>
                    updateSettings({ showDueTodayInMyDay: checked })
                  }
                />
                <SettingToggleRow
                  label={t("settings.showOverdueInMyDay")}
                  checked={settings.showOverdueInMyDay}
                  onChange={(checked) =>
                    updateSettings({ showOverdueInMyDay: checked })
                  }
                />
                <SettingRow
                  label={t("settings.myDayRollover")}
                  htmlFor="myday-rollover-select"
                >
                  <select
                    id="myday-rollover-select"
                    className="settings-select"
                    value={settings.myDayRollover}
                    onChange={(e) =>
                      updateSettings({
                        myDayRollover: e.target.value as MyDayRolloverMode,
                      })
                    }
                  >
                    <option value="off">
                      {t("settings.myDayRolloverOff")}
                    </option>
                    <option value="prompt">
                      {t("settings.myDayRolloverPrompt")}
                    </option>
                    <option value="auto">
                      {t("settings.myDayRolloverAuto")}
                    </option>
                  </select>
                </SettingRow>
              </SettingGroup>
            </>
          ) : null}

          {activeTab === "widget" ? (
            <>
              <SettingGroup title={t("widget.addTitle")}>
                <div className="widget-gallery">
                  {widgetTypeOptions.map((type) => (
                    <div className="widget-gallery-card" key={type}>
                      <WidgetPreview type={type} />
                      <div className="widget-gallery-meta">
                        <b>{widgetTypeLabel(type)}</b>
                        <button
                          type="button"
                          className="btn small"
                          aria-label={t("widget.addType", { type: widgetTypeLabel(type) })}
                          onClick={() => addWidgetInstance(type)}
                        >
                          <PlusIcon aria-hidden="true" />
                          {t("widget.add")}
                        </button>
                      </div>
                    </div>
                  ))}
                </div>
              </SettingGroup>

              <SettingGroup title={t("widget.instances")}>
                {widgetInstances.length === 0 ? (
                  <div className="widget-instances-empty">
                    {t("widget.noInstances")}
                  </div>
                ) : (
                  <div className="widget-instance-list">
                    {widgetInstances.map((instance) => {
                      const name = widgetTypeLabel(instance.type);
                      const sources = instance.type === "list"
                        ? widgetViewOptions.find((option) => option.key === instance.viewKey)?.label ??
                          t("widget.listUnavailable")
                        : instance.sourceIds === undefined
                          ? t("widget.allSources")
                          : widgetSources
                              .filter((source) => instance.sourceIds?.includes(source.id))
                              .map((source) => displayListName(source, locale))
                              .join(" / ") || t("widget.noSource");
                      const description = `${layerLabel(instance.pinMode)} · ${sources}`;
                      return (
                        <div
                          className={`widget-instance-item widget-kind-${instance.type}`}
                          key={instance.id}
                          data-widget-instance={instance.id}
                        >
                          <div className="settings-row widget-instance-row">
                            <span className="settings-row-icon">
                              {widgetTypeIcon(instance.type)}
                            </span>
                            <span className="settings-row-text">
                              <span className="settings-row-title">
                                {name}
                              </span>
                              <span className="settings-row-desc" title={description}>
                                {description}
                              </span>
                            </span>
                            <span className="settings-row-control widget-instance-actions">
                              <ToggleSwitch
                                showText={false}
                                checked={instance.enabled}
                                ariaLabel={`${name} · ${description}`}
                                onChange={(next) =>
                                  toggleWidgetInstance(instance, next)
                                }
                              />
                              <button
                                type="button"
                                className="btn small widget-configure"
                                aria-label={`${t("common.set")} · ${name} · ${sources}`}
                                title={t("widget.settings")}
                                onClick={() => setEditingWidgetId(instance.id)}
                              >
                                <SlidersIcon size={15} />
                                <span>{t("common.set")}</span>
                              </button>
                              <button
                                type="button"
                                className="icon-btn widget-remove"
                                title={t("widget.removeWidget")}
                                aria-label={`${t("widget.removeWidget")} · ${name} · ${sources}`}
                                onClick={() => removeWidgetInstance(instance)}
                              >
                                <TrashIcon size={15} />
                              </button>
                            </span>
                          </div>
                        </div>
                      );
                    })}
                  </div>
                )}
              </SettingGroup>
              {editingWidget ? (
                <Modal
                  title={t("widget.settings")}
                  onClose={() => setEditingWidgetId(null)}
                >
                  <div className="widget-editor-form">
                    <div className="settings-segmented widget-editor-types" role="group" aria-label={t("widget.type")}>
                      {widgetTypeOptions.map((type) => (
                        <button
                          type="button"
                          key={type}
                          className={`settings-seg-tab ${editingWidget.type === type ? "active" : ""}`}
                          aria-pressed={editingWidget.type === type}
                          onClick={() => editWidget({ type })}
                        >
                          {widgetTypeIcon(type)}{widgetTypeLabel(type)}
                        </button>
                      ))}
                    </div>
                    {editingWidget.type === "list" ? (
                      <div className="widget-editor-field">
                        <span className="widget-editor-label">
                          {t("widget.chooseView")}
                        </span>
                        <select
                          className="settings-select widget-editor-view"
                          aria-label={t("widget.chooseView")}
                          value={editingWidget.viewKey ?? "smart:myday"}
                          onChange={(event) =>
                            editWidget({ viewKey: event.target.value as DesktopWidgetListViewKey })
                          }
                        >
                          {!widgetViewOptions.some((option) => option.key === editingWidget.viewKey) ? (
                            <option value={editingWidget.viewKey ?? "smart:myday"} disabled>
                              {t("widget.listUnavailable")}
                            </option>
                          ) : null}
                          <optgroup label={t("widget.smartLists")}>
                            {widgetViewOptions.filter((option) => option.kind === "smart").map((option) => (
                              <option key={option.key} value={option.key}>{option.label}</option>
                            ))}
                          </optgroup>
                          <optgroup label={t("widget.customLists")}>
                            {widgetViewOptions.filter((option) => option.kind === "list").map((option) => (
                              <option key={option.key} value={option.key}>{option.label}</option>
                            ))}
                          </optgroup>
                        </select>
                      </div>
                    ) : (
                      <div className="widget-editor-field widget-editor-field-top">
                        <span className="widget-editor-label">
                          {t("widget.sources")}
                        </span>
                        <div
                          className="widget-editor-sources"
                          role="group"
                          aria-label={t("widget.sources")}
                        >
                          {widgetSources.map((list) => {
                            const checked = selectedSources.includes(list.id);
                            return (
                              <label
                                key={list.id}
                                className="widget-editor-source"
                              >
                                <input
                                  type="checkbox"
                                  checked={checked}
                                  disabled={checked && selectedSources.length === 1}
                                  onChange={() => editWidget({ toggleSource: list.id })}
                                />
                                <i
                                  style={{
                                    background: listAccentColor(
                                      list.theme,
                                      widgetUiDark,
                                    ),
                                  }}
                                />
                                <span title={displayListName(list, locale)}>{displayListName(list, locale)}</span>
                              </label>
                            );
                          })}
                        </div>
                        {selectedSources.length === 0 && (
                          <p className="widget-editor-hint" role="alert">{t("widget.noSource")}</p>
                        )}
                      </div>
                    )}
                    <div className="widget-editor-field">
                      <span className="widget-editor-label">
                        {t("widget.showCompleted")}
                      </span>
                      <div className="widget-editor-control">
                        <ToggleSwitch
                          showText={false}
                          checked={editingWidget.includeCompleted}
                          ariaLabel={t("widget.showCompleted")}
                          onChange={(includeCompleted) => editWidget({ includeCompleted })}
                        />
                      </div>
                    </div>
                    {editingWidget.type !== "list" ? (
                      <div className="widget-editor-field">
                        <span className="widget-editor-label">
                          {t("widget.showTimeblocks")}
                        </span>
                        <div className="widget-editor-control">
                          <ToggleSwitch
                            showText={false}
                            checked={editingWidget.includeTimeblocks}
                            ariaLabel={t("widget.showTimeblocks")}
                            onChange={(includeTimeblocks) => editWidget({ includeTimeblocks })}
                          />
                        </div>
                      </div>
                    ) : null}
                    <h3 className="widget-editor-section">{t("widget.windowOptions")}</h3>
                    <div className="widget-editor-field">
                      <span className="widget-editor-label">
                        {t("widget.opacity")}
                      </span>
                      <div className="widget-editor-control widget-editor-slider">
                        <input
                          type="range"
                          min={50}
                          max={100}
                          step={2}
                          value={Math.round(editingWidget.opacity * 100)}
                          aria-label={t("widget.opacity")}
                          onChange={(e) =>
                            editWidget({ opacity: Number(e.target.value) / 100 })
                          }
                        />
                        <span className="widget-editor-value">
                          {Math.round(editingWidget.opacity * 100)}%
                        </span>
                      </div>
                    </div>
                    <div className="widget-editor-field">
                      <span className="widget-editor-label">{t("widget.clickThrough")}</span>
                      <ToggleSwitch
                        showText={false}
                        checked={editingWidget.clickThrough}
                        ariaLabel={t("widget.clickThrough")}
                        onChange={(clickThrough) => editWidget({ clickThrough })}
                      />
                    </div>
                    {editingWidget.clickThrough && (
                      <p className="widget-editor-hint">{t("widget.clickThroughHint")}</p>
                    )}
                  </div>
                </Modal>
              ) : null}
            </>
          ) : null}

          {activeTab === "notifications" ? (
            <SettingGroup>
              <SettingToggleRow
                label={t("date.reminder")}
                checked={settings.reminderEnabled}
                onChange={(checked) =>
                  updateSettings({ reminderEnabled: checked })
                }
              />
              <SettingRow
                label={t("notifications.badgeLabel")}
                htmlFor="app-badge-select"
              >
                <select
                  id="app-badge-select"
                  className="settings-select"
                  value={settings.appBadgeMode}
                  onChange={(e) =>
                    updateSettings({
                      appBadgeMode: e.target.value as AppBadgeMode,
                    })
                  }
                >
                  {APP_BADGE_OPTIONS.map((opt) => (
                    <option key={opt.value} value={opt.value}>
                      {t(opt.labelKey)}
                    </option>
                  ))}
                </select>
              </SettingRow>
            </SettingGroup>
          ) : null}

          {activeTab === "syncData" ? (
            <>
              <SettingGroup title={t("settings.group.sync")}>
                <div
                  className="settings-row clickable"
                  role="button"
                  tabIndex={0}
                  onClick={() => openDialog("sync")}
                  onKeyDown={(e) => {
                    if (e.key === "Enter" || e.key === " ") {
                      e.preventDefault();
                      openDialog("sync");
                    }
                  }}
                >
                  <span className="settings-row-icon">
                    <CloudIcon size={16} strokeWidth={1.5} />
                  </span>
                  <div className="settings-row-text">
                    <div className="settings-row-title">{t("sync.title")}</div>
                    <div
                      className={`settings-row-desc ${sync.error ? "error" : ""}`}
                    >
                      {syncSummary}
                    </div>
                  </div>
                  <div className="settings-row-control">
                    {hasWebdav ? (
                      <button
                        type="button"
                        className="settings-chip-btn primary"
                        disabled={sync.running}
                        onClick={(e) => {
                          e.stopPropagation();
                          void syncNow();
                        }}
                      >
                        {sync.running
                          ? t("settings.syncingShort")
                          : t("settings.syncNowShort")}
                      </button>
                    ) : null}
                    <ChevronRightIcon
                      size={16}
                      strokeWidth={1.5}
                      className="settings-action-chevron"
                    />
                  </div>
                </div>

                {hasWebdav ? (
                  <SettingRow
                    icon={<RefreshIcon size={16} strokeWidth={1.5} />}
                    label={t("sync.autoSyncOnChange")}
                    description={t("sync.autoSyncOnChangeDesc")}
                  >
                    <ToggleSwitch
                      checked={Boolean(settings.webdavAutoSyncOnChange)}
                      ariaLabel={t("sync.autoSyncOnChange")}
                      onChange={(next) =>
                        updateSettings({ webdavAutoSyncOnChange: next })
                      }
                    />
                  </SettingRow>
                ) : null}

                <button
                  type="button"
                  className="settings-row clickable"
                  onClick={() => openDialog("agent")}
                >
                  <span className="settings-row-icon">
                    <BotIcon size={16} strokeWidth={1.5} />
                  </span>
                  <span className="settings-row-text">
                    <span className="settings-row-title">
                      {t("agentGuide.title")}
                    </span>
                    <span
                      className={`settings-row-desc ${
                        agentReadiness.status === "encrypted_unsupported"
                          ? "error"
                          : ""
                      }`}
                    >
                      {agentSummary}
                    </span>
                  </span>
                  <span className="settings-row-control">
                    <ChevronRightIcon
                      size={16}
                      strokeWidth={1.5}
                      className="settings-action-chevron"
                    />
                  </span>
                </button>

                <button
                  type="button"
                  className="settings-row clickable"
                  onClick={() => openDialog("migration")}
                >
                  <span className="settings-row-icon">
                    <RefreshIcon size={16} strokeWidth={1.5} />
                  </span>
                  <span className="settings-row-text">
                    <span className="settings-row-title">
                      {t("settings.migration")}
                    </span>
                  </span>
                  <span className="settings-row-control">
                    <ChevronRightIcon
                      size={16}
                      strokeWidth={1.5}
                      className="settings-action-chevron"
                    />
                  </span>
                </button>
              </SettingGroup>

              <SettingGroup title={t("settings.group.backup")}>
                <SettingRow
                  label={t("settings.exportData")}
                  icon={<DownloadIcon size={16} strokeWidth={1.5} />}
                >
                  <button
                    type="button"
                    className="settings-chip-btn"
                    disabled={busy !== null}
                    onClick={() => void doExportJson()}
                  >
                    JSON
                  </button>
                  <button
                    type="button"
                    className="settings-chip-btn"
                    disabled={busy !== null}
                    onClick={() => void doExportCsv()}
                  >
                    CSV
                  </button>
                </SettingRow>

                <SettingRow
                  label={t("settings.importData")}
                  icon={<UploadIcon size={16} strokeWidth={1.5} />}
                >
                  <button
                    type="button"
                    className="settings-chip-btn"
                    disabled={busy !== null}
                    onClick={() => void doImportJson()}
                  >
                    JSON
                  </button>
                  <button
                    type="button"
                    className="settings-chip-btn"
                    disabled={busy !== null}
                    onClick={() => void doImportCsv()}
                  >
                    CSV
                  </button>
                </SettingRow>

                <SettingRow
                  label={t("settings.autoPurge")}
                  icon={<ClockIcon size={16} strokeWidth={1.5} />}
                  htmlFor="purge-days-select"
                >
                  <select
                    id="purge-days-select"
                    className="settings-select"
                    value={settings.autoPurgeCompletedDays}
                    onChange={(e) =>
                      updateSettings({
                        autoPurgeCompletedDays: Math.max(
                          0,
                          Number(e.target.value) || 0,
                        ),
                      })
                    }
                  >
                    {purgeOptions.map((days) => (
                      <option key={days} value={days}>
                        {days === 0
                          ? t("common.off")
                          : t("settings.autoPurgeDays", { days })}
                      </option>
                    ))}
                  </select>
                </SettingRow>

                {dataDirStatus.state === "ready" ? (
                  <button
                    type="button"
                    className="settings-row clickable"
                    title={dataDirStatus.path}
                    onClick={() => void copyDataDir()}
                  >
                    <span className="settings-row-icon">
                      <FolderIcon size={16} strokeWidth={1.5} />
                    </span>
                    <span className="settings-row-text">
                      <span className="settings-row-title">
                        {t("settings.dataDirShort")}
                      </span>
                      <span className="settings-row-desc mono">
                        {copiedPath
                          ? t("settings.copiedPath")
                          : dataDirStatus.path}
                      </span>
                    </span>
                    <span className="settings-row-control">
                      <CopyIcon
                        size={14}
                        strokeWidth={1.5}
                        className="settings-action-chevron"
                      />
                    </span>
                  </button>
                ) : dataDirStatus.state === "unavailable" ? (
                  <SettingRow
                    label={t("settings.dataDirShort")}
                    description={t("settings.browserStorage")}
                    icon={<FolderIcon size={16} strokeWidth={1.5} />}
                  />
                ) : null}
              </SettingGroup>
            </>
          ) : null}

          {activeTab === "about" ? (
            <>
              <SettingGroup>
                <div className="settings-about-row">
                  <div className="settings-about-logo">
                    <img src={assetUrl("logo.png")} alt="" />
                  </div>
                  <div className="settings-about-heading">
                    <div className="settings-about-name">To Do</div>
                    <div
                      className="settings-about-sub"
                      onClick={handleVersionTap}
                      style={{ userSelect: "none" }}
                    >
                      {t("settings.aboutVersion", { version: APP_VERSION })}
                    </div>
                  </div>
                  <button
                    type="button"
                    className="btn small settings-about-check-btn"
                    disabled={updateChecking}
                    onClick={() => void handleCheckUpdate()}
                  >
                    <RefreshIcon
                      size={13}
                      className={updateChecking ? "spin" : undefined}
                    />
                    <span>
                      {updateChecking
                        ? t("updater.checking")
                        : t("settings.checkUpdate")}
                    </span>
                  </button>
                </div>

                {updateStatus ? (
                  <div
                    className={`settings-update-status-row ${updateStatus.kind}`}
                  >
                    <span>{updateStatus.text}</span>
                    {updateStatus.kind === "available" && updateInfo ? (
                      <button
                        type="button"
                        className="btn small primary"
                        onClick={() => setUpdateDialogOpen(true)}
                      >
                        {t("updater.viewUpdate")}
                      </button>
                    ) : null}
                  </div>
                ) : null}

                <SettingToggleRow
                  label={t("settings.autoCheckUpdates")}
                  checked={settings.autoCheckUpdates}
                  onChange={(v) => updateSettings({ autoCheckUpdates: v })}
                />
                {prereleaseUnlocked || settings.includePrereleaseUpdates ? (
                  <SettingToggleRow
                    label={t("settings.includePrereleaseUpdates")}
                    checked={Boolean(settings.includePrereleaseUpdates)}
                    onChange={(v) =>
                      updateSettings({ includePrereleaseUpdates: v })
                    }
                  />
                ) : null}
              </SettingGroup>

              <SettingGroup title={t("settings.group.links")}>
                <button
                  type="button"
                  className="settings-row clickable"
                  onClick={() => void openExternal(REPO_URL)}
                >
                  <span className="settings-row-icon">
                    <OpenIcon size={15} strokeWidth={1.5} />
                  </span>
                  <span className="settings-row-text">
                    <span className="settings-row-title">
                      {t("settings.githubRepo")}
                    </span>
                  </span>
                  <span className="settings-row-control">
                    <ChevronRightIcon
                      size={16}
                      strokeWidth={1.5}
                      className="settings-action-chevron"
                    />
                  </span>
                </button>
                <button
                  type="button"
                  className="settings-row clickable"
                  onClick={() => void openExternal(CHANGELOG_URL)}
                >
                  <span className="settings-row-icon">
                    <SparklesIcon size={15} strokeWidth={1.5} />
                  </span>
                  <span className="settings-row-text">
                    <span className="settings-row-title">
                      {t("settings.changelog")}
                    </span>
                  </span>
                  <span className="settings-row-control">
                    <ChevronRightIcon
                      size={16}
                      strokeWidth={1.5}
                      className="settings-action-chevron"
                    />
                  </span>
                </button>
                <button
                  type="button"
                  className="settings-row clickable"
                  onClick={() => void openExternal(BUG_REPORT_URL)}
                >
                  <span className="settings-row-icon">
                    <InfoIcon size={15} strokeWidth={1.5} />
                  </span>
                  <span className="settings-row-text">
                    <span className="settings-row-title">
                      {t("settings.bugReport")}
                    </span>
                  </span>
                  <span className="settings-row-control">
                    <ChevronRightIcon
                      size={16}
                      strokeWidth={1.5}
                      className="settings-action-chevron"
                    />
                  </span>
                </button>
                <button
                  type="button"
                  className="settings-row clickable"
                  onClick={() => void openExternal(FEATURE_REQUEST_URL)}
                >
                  <span className="settings-row-icon">
                    <LightbulbIcon size={15} strokeWidth={1.5} />
                  </span>
                  <span className="settings-row-text">
                    <span className="settings-row-title">
                      {t("settings.featureRequest")}
                    </span>
                  </span>
                  <span className="settings-row-control">
                    <ChevronRightIcon
                      size={16}
                      strokeWidth={1.5}
                      className="settings-action-chevron"
                    />
                  </span>
                </button>
                <button
                  type="button"
                  className="settings-row clickable"
                  onClick={() => void copyAppInfo()}
                >
                  <span className="settings-row-icon">
                    <CopyIcon size={15} strokeWidth={1.5} />
                  </span>
                  <span className="settings-row-text">
                    <span className="settings-row-title">
                      {copiedAbout
                        ? t("settings.copied")
                        : t("settings.copyVersionInfo")}
                    </span>
                  </span>
                </button>
              </SettingGroup>

              {starBannerVisible ? (
                <div className="settings-star-banner">
                  <StarFilledIcon size={16} className="settings-star-icon" />
                  <span className="settings-star-text">
                    {t("settings.starBanner")}
                  </span>
                  <button
                    type="button"
                    className="btn small settings-star-cta"
                    onClick={() => void openExternal(REPO_URL)}
                  >
                    <OpenIcon size={13} />
                    <span>{t("settings.starCta")}</span>
                  </button>
                  <button
                    type="button"
                    className="settings-star-close"
                    onClick={() => setStarBannerVisible(false)}
                    aria-label={t("settings.closeNotice")}
                  >
                    <CloseIcon size={14} />
                  </button>
                </div>
              ) : null}
            </>
          ) : null}
        </div>
      </div>

      {editingProfile ? (
        <Modal
          title={t("settings.editProfileShort")}
          narrow
          onClose={() => setEditingProfile(false)}
          footer={
            <>
              <span className="spacer" />
              <button
                type="button"
                className="btn"
                onClick={() => setEditingProfile(false)}
              >
                {t("common.cancel")}
              </button>
              <button
                type="button"
                className="btn primary"
                onClick={saveProfile}
              >
                {t("common.save")}
              </button>
            </>
          }
        >
          <div className="profile-modal-avatar-box">
            <button
              type="button"
              className={`profile-modal-avatar ${avatarUrl ? "has-photo" : "has-logo"}`}
              onClick={() => void pickAvatar()}
              title={t("settings.changeAvatar")}
              aria-label={t("settings.changeAvatar")}
            >
              <img
              src={avatarUrl ?? assetUrl("logo.png")}
              alt=""
              onError={avatarUrl ? onAvatarError : undefined}
            />
              <span className="profile-modal-avatar-badge" aria-hidden>
                <EditIcon size={12} strokeWidth={2} />
              </span>
            </button>
            {hasCustomAvatar ? (
              <button
                type="button"
                className="profile-modal-reset"
                onClick={clearAvatar}
              >
                {t("settings.resetAvatar")}
              </button>
            ) : null}
          </div>
          <div
            onKeyDown={(e) => {
              if (e.key === "Enter") {
                e.preventDefault();
                saveProfile();
              }
            }}
          >
            <div className="form-row">
              <label htmlFor="profile-name-input">
                {t("settings.nickname")}
              </label>
              <input
                id="profile-name-input"
                type="text"
                autoFocus
                value={nameDraft}
                placeholder="To Do"
                onChange={(e) => setNameDraft(e.target.value)}
              />
            </div>
            <div className="form-row">
              <label htmlFor="profile-subtitle-input">
                {t("settings.subtitle")}
              </label>
              <input
                id="profile-subtitle-input"
                type="text"
                value={subtitleDraft}
                placeholder={
                  settings.webdavUser
                    ? t("settings.subtitleDefaultUser", {
                        user: settings.webdavUser,
                      })
                    : t("settings.subtitleBlank")
                }
                onChange={(e) => setSubtitleDraft(e.target.value)}
              />
            </div>
          </div>
        </Modal>
      ) : null}
      {updateDialogOpen && updateInfo ? (
        <UpdateDialog
          info={updateInfo}
          onClose={() => setUpdateDialogOpen(false)}
        />
      ) : null}
    </div>
  );
}

function ShortcutRecorder({ id, value, other, disabled, onChange }: {
  id: string;
  value: string;
  other: string;
  disabled: boolean;
  onChange: (key: string) => void;
}) {
  const { t } = useI18n();
  const [recording, setRecording] = useState(false);
  const [warning, setWarning] = useState("");
  const [error, setError] = useState<"invalid" | "duplicate" | null>(null);

  function accept(key: string) {
    const decision = shortcutDecision(key, other);
    if (decision === "duplicate") {
      setError("duplicate");
      return;
    }
    setRecording(false);
    setError(null);
    if (decision === "confirm") setWarning(key);
    else onChange(key);
  }

  useEffect(() => {
    if (!recording) return;
    const capture = (event: Event) => {
      event.preventDefault();
      accept((event as CustomEvent<string>).detail);
    };
    const cancel = () => setRecording(false);
    window.addEventListener(recordedShortcutEvent, capture);
    window.addEventListener("blur", cancel);
    return () => {
      window.removeEventListener(recordedShortcutEvent, capture);
      window.removeEventListener("blur", cancel);
    };
  }, [recording, other, onChange]);

  return (
    <>
      <div className="shortcut-recorder">
        <button
          id={id}
          type="button"
          className={`btn small${recording ? " primary" : ""}`}
          disabled={disabled}
          aria-pressed={recording}
          title={t("settings.shortcutRecord")}
          onClick={(e) => {
            e.currentTarget.focus();
            setError(null);
            setRecording(true);
          }}
          onBlur={() => setRecording(false)}
          onKeyDown={(e) => {
            if (!recording || e.code === "Tab") return;
            e.preventDefault();
            e.stopPropagation();
            const result = readShortcut(e.nativeEvent);
            if (result === "wait") return;
            if (result === "cancel") setRecording(false);
            else if (result === "invalid") setError("invalid");
            else accept(result);
          }}
        >
          {recording ? t("settings.shortcutListening") : value || t("settings.shortcutRecord")}
        </button>
        {value && (
          <button type="button" className="btn small" disabled={disabled} onClick={() => onChange("")}>
            {t("common.clear")}
          </button>
        )}
        {recording && error && (
          <span className="settings-row-desc error" role="alert">
            {t(error === "duplicate" ? "settings.shortcutDuplicate" : "settings.shortcutInvalid")}
          </span>
        )}
      </div>
      {warning && createPortal(
        <Modal
          narrow
          title={warning}
          onClose={() => setWarning("")}
          footer={
            <>
              <button type="button" autoFocus className="btn" onClick={() => setWarning("")}>
                {t("common.cancel")}
              </button>
              <button type="button" className="btn primary" onClick={() => {
                setWarning("");
                onChange(warning);
              }}>
                {t("settings.shortcutUse")}
              </button>
            </>
          }
        >
          {t("settings.shortcutAltGr")}
        </Modal>,
        document.body,
      )}
    </>
  );
}

function SettingGroup({
  title,
  children,
}: {
  title?: string;
  children: ReactNode;
}) {
  return (
    <section className="settings-group">
      {title ? <h3 className="settings-group-title">{title}</h3> : null}
      <div className="settings-card-list">{children}</div>
    </section>
  );
}

function SettingRow({
  label,
  description,
  icon,
  htmlFor,
  children,
}: {
  label: string;
  description?: string;
  icon?: ReactNode;
  htmlFor?: string;
  children?: ReactNode;
}) {
  return (
    <div className="settings-row">
      {icon ? <span className="settings-row-icon">{icon}</span> : null}
      <div className="settings-row-text">
        {htmlFor ? (
          <label className="settings-row-title" htmlFor={htmlFor}>
            {label}
          </label>
        ) : (
          <div className="settings-row-title">{label}</div>
        )}
        {description ? (
          <div className="settings-row-desc">{description}</div>
        ) : null}
      </div>
      {children ? <div className="settings-row-control">{children}</div> : null}
    </div>
  );
}

function SettingToggleRow({
  label,
  description,
  checked,
  onChange,
}: {
  label: string;
  description?: string;
  checked: boolean;
  onChange: (checked: boolean) => void;
}) {
  return (
    <SettingRow label={label} description={description}>
      <ToggleSwitch checked={checked} ariaLabel={label} onChange={onChange} />
    </SettingRow>
  );
}
