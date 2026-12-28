import { useEffect, useMemo, useRef, useState } from "react";
import {
  ActivityIndicator,
  Alert,
  AppState,
  Image,
  Linking,
  Platform,
  Pressable,
  ScrollView,
  Share,
  StyleSheet,
  Text,
  View,
} from "react-native";
import Constants from "expo-constants";
import * as DocumentPicker from "expo-document-picker";
import * as FileSystem from "expo-file-system/legacy";
import { router, type Href } from "expo-router";
import * as Sharing from "expo-sharing";
import { useSafeAreaInsets } from "react-native-safe-area-context";
import {
  Bell,
  BellDot,
  BellOff,
  Bot,
  Calendar,
  CalendarDays,
  Check,
  CheckCircle2,
  ChevronRight,
  Clock,
  Cloud,
  Copy,
  Download,
  ExternalLink,
  Infinity as InfinityIcon,
  Info,
  Lightbulb,
  RefreshCw,
  Sparkles,
  Star,
  Sunrise,
  Upload,
  X,
} from "lucide-react-native";
import {
  appBadgeModeLabel,
  createLogger,
  formatLogError,
  formatTimestamp,
  getAgentBridgeReadiness,
  profileDisplay,
  todayISO,
  weekStartsOnLabel,
  type MessageKey,
  type MyDayRolloverMode,
  type ToggleableSmartViewId,
} from "@macrohard-todo/core";
import { ActionSheet } from "../../src/components/ActionSheet";
import { useI18n } from "../../src/hooks/useI18n";
import {
  ensureNotificationPermissionWithAlert,
  getNotificationPermissionState,
  syncNotificationsAndBadgeNow,
  type NotificationPermissionState,
} from "../../src/notifications/scheduler";
import { useMobileStore } from "../../src/store/useMobileStore";
import { useAvatar } from "../../src/hooks/useAvatar";
import { APP_LOGO } from "../../src/theme/backgrounds";
import { usePalette } from "../../src/theme/colors";
import { PickerValueRow, SwitchRow } from "../../src/components/PickerValueRow";
import {
  playMobileCompletionSound,
  previewMobileHaptic,
} from "../../src/utils/feedback";
import {
  checkForMobileUpdate,
  showMobileUpdateAlert,
} from "../../src/utils/updater";

const THEME_OPTIONS: readonly {
  value: "light" | "dark" | "system";
  labelKey: MessageKey;
}[] = [
  { value: "light", labelKey: "theme.light" },
  { value: "dark", labelKey: "theme.dark" },
  { value: "system", labelKey: "theme.system" },
];

const SMART_LIST_ITEMS: {
  id: ToggleableSmartViewId;
  labelKey: MessageKey;
  color: string;
}[] = [
  { id: "tomorrow", labelKey: "view.tomorrow", color: "#2564cf" },
  { id: "important", labelKey: "view.important", color: "#c239b3" },
  { id: "planned", labelKey: "view.planned", color: "#0f766e" },
  { id: "completed", labelKey: "view.completed", color: "#64748b" },
  { id: "all", labelKey: "view.all", color: "#4f46e5" },
];

const APP_VERSION = Constants.expoConfig?.version ?? "0.1.0";
const REPO_URL = "https://github.com/lei-ctyh/MacroHardTodo";
const CHANGELOG_URL = `${REPO_URL}/blob/master/CHANGELOG.md`;
const BUG_REPORT_URL = `${REPO_URL}/issues/new?template=bug_report.yml`;
const FEATURE_REQUEST_URL = `${REPO_URL}/issues/new?template=feature_request.yml`;

function SmartListIcon({
  id,
  color,
}: {
  id: ToggleableSmartViewId;
  color: string;
}) {
  switch (id) {
    case "tomorrow":
      return <Sunrise size={18} color={color} />;
    case "important":
      return <Star size={18} color={color} />;
    case "planned":
      return <Calendar size={18} color={color} />;
    case "calendar":
      return <CalendarDays size={18} color={color} />;
    case "completed":
      return <CheckCircle2 size={18} color={color} />;
    case "all":
      return <InfinityIcon size={18} color={color} />;
  }
}

export default function SettingsScreen() {
  const insets = useSafeAreaInsets();
  const palette = usePalette();
  const { locale, t } = useI18n();
  const db = useMobileStore((s) => s.db);
  const settings = db.settings;
  const sync = useMobileStore((s) => s.sync);
  const updateSettings = useMobileStore((s) => s.updateSettings);
  const syncNow = useMobileStore((s) => s.syncNow);
  const exportJson = useMobileStore((s) => s.exportJson);
  const importJson = useMobileStore((s) => s.importJson);
  const exportCsv = useMobileStore((s) => s.exportCsv);
  const importCsv = useMobileStore((s) => s.importCsv);
  const { avatarUri } = useAvatar();

  const profile = useMemo(() => profileDisplay(db), [db]);
  const [starBannerVisible, setStarBannerVisible] = useState(true);
  const [checkingUpdate, setCheckingUpdate] = useState(false);
  const [dataBusy, setDataBusy] = useState<
    "export-json" | "export-csv" | "import-json" | "import-csv" | null
  >(null);
  const [updateStatus, setUpdateStatus] = useState<{
    kind: "ok" | "err" | "available";
    text: string;
  } | null>(null);
  const [prereleaseUnlocked, setPrereleaseUnlocked] = useState(
    Boolean(settings.includePrereleaseUpdates),
  );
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

  const settingsLog = useMemo(() => createLogger("mobile.settings"), []);

  const handleExport = async (format: "json" | "csv") => {
    if (dataBusy) return;
    setDataBusy(format === "json" ? "export-json" : "export-csv");
    try {
      const baseDir = FileSystem.cacheDirectory ?? FileSystem.documentDirectory;
      if (!baseDir) throw new Error("No writable cache directory");
      const filename =
        format === "json"
          ? `macrohard-todo-backup-${todayISO()}.json`
          : `macrohard-todo-${todayISO()}.csv`;
      const targetUri = `${baseDir}${filename}`;
      if (format === "json") {
        await exportJson(targetUri);
      } else {
        await exportCsv(targetUri);
      }
      if (await Sharing.isAvailableAsync()) {
        await Sharing.shareAsync(targetUri, {
          mimeType: format === "json" ? "application/json" : "text/csv",
          UTI:
            format === "json"
              ? "public.json"
              : "public.comma-separated-values-text",
          dialogTitle: t(
            format === "json" ? "settings.exportJson" : "settings.exportCsv",
          ),
        });
      } else {
        Alert.alert(
          t(format === "json" ? "settings.exportedJson" : "settings.exportedCsv"),
          targetUri,
        );
      }
    } catch (err) {
      settingsLog.warn("Export data failed", {
        format,
        error: formatLogError(err),
      });
      Alert.alert(
        t("settings.section.syncData"),
        t("settings.exportFailed", { err: err instanceof Error ? err.message : String(err) }),
      );
    } finally {
      setDataBusy(null);
    }
  };

  const handleImport = async (format: "json" | "csv") => {
    if (dataBusy) return;
    try {
      const picked = await DocumentPicker.getDocumentAsync({
        type:
          format === "json"
            ? ["application/json", "*/*"]
            : ["text/csv", "text/comma-separated-values", "*/*"],
        copyToCacheDirectory: true,
        multiple: false,
      });
      if (picked.canceled || !picked.assets?.[0]) return;
      setDataBusy(format === "json" ? "import-json" : "import-csv");
      if (format === "json") {
        await importJson(picked.assets[0].uri);
        Alert.alert(t("settings.section.syncData"), t("settings.importedJson"));
      } else {
        await importCsv(picked.assets[0].uri);
        Alert.alert(t("settings.section.syncData"), t("settings.importedCsv"));
      }
    } catch (err) {
      settingsLog.warn("Import data failed", {
        format,
        error: formatLogError(err),
      });
      Alert.alert(
        t("settings.section.syncData"),
        t("settings.importFailed", { err: err instanceof Error ? err.message : String(err) }),
      );
    } finally {
      setDataBusy(null);
    }
  };

  const handleShareAppInfo = async () => {
    try {
      await Share.share({
        title: "To Do",
        message: `To Do v${APP_VERSION}\nDevice: ${db.deviceId}`,
      });
    } catch {
      // User dismissed share sheet
    }
  };

  const handleCheckUpdate = async () => {
    if (checkingUpdate) return;
    setCheckingUpdate(true);
    setUpdateStatus(null);
    try {
      const res = await checkForMobileUpdate(
        Boolean(settings.includePrereleaseUpdates),
      );
      updateSettings({ lastUpdateCheckAt: Date.now() });
      if (res.hasUpdate) {
        setUpdateStatus({
          kind: "available",
          text: t("updater.availableShort", { version: res.release.version }),
        });
        showMobileUpdateAlert(res, {
          t,
          locale,
          onSkip: (version) =>
            updateSettings({ skippedUpdateVersion: version }),
        });
      } else {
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
      setCheckingUpdate(false);
    }
  };
  const [rolloverSheetOpen, setRolloverSheetOpen] = useState(false);
  const [notifPerm, setNotifPerm] =
    useState<NotificationPermissionState>("undetermined");

  const rolloverLabel =
    settings.myDayRollover === "auto"
      ? t("settings.myDayRolloverAuto")
      : settings.myDayRollover === "prompt"
        ? t("settings.myDayRolloverPrompt")
        : t("settings.myDayRolloverOff");

  useEffect(() => {
    let alive = true;
    const refreshPerm = () => {
      void getNotificationPermissionState().then((st) => {
        if (alive) setNotifPerm(st);
      });
    };
    refreshPerm();
    const sub = AppState.addEventListener("change", (state) => {
      if (state === "active") refreshPerm();
    });
    return () => {
      alive = false;
      sub.remove();
    };
  }, []);

  const handleToggleReminder = async (enabled: boolean) => {
    updateSettings({ reminderEnabled: enabled });
    if (enabled) {
      const state = await ensureNotificationPermissionWithAlert(t);
      setNotifPerm(state);
    }
    await syncNotificationsAndBadgeNow(useMobileStore.getState().db);
  };

  const handlePermissionRowPress = async () => {
    if (notifPerm === "undetermined") {
      const state = await ensureNotificationPermissionWithAlert(t);
      setNotifPerm(state);
      if (state === "granted") {
        await syncNotificationsAndBadgeNow(useMobileStore.getState().db);
      }
      return;
    }
    void Linking.openSettings().catch(() => {});
  };

  const openProfileEdit = () => {
    router.push("/settings/profile");
  };

  const openExternal = (url: string) => {
    void Linking.openURL(url).catch(() => {});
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
          ? t("settings.lastSync", { time: formatTimestamp(settings.lastSyncAt) })
          : t("settings.notSyncedYet")
        : t("settings.notConfigured");

  const purgeLabel =
    settings.autoPurgeCompletedDays === 0
      ? t("common.off")
      : t("settings.autoPurgeDays", { days: settings.autoPurgeCompletedDays });

  const languageLabel =
    settings.language === "en"
      ? t("language.en")
      : settings.language === "zh-CN"
        ? t("language.zhCN")
        : t("language.system");

  return (
    <View style={[styles.container, { backgroundColor: palette.bgGrouped }]}>
      {/* 标准 iOS Page Sheet 顶部栏（iOS 抽屉自带顶部避让，不叠加 insets.top） */}
      <View
        style={[
          styles.header,
          {
            backgroundColor: palette.card,
            borderBottomColor: palette.border,
            paddingTop: Platform.OS === "ios" ? 16 : insets.top + 12,
          },
        ]}
      >
        <View style={styles.headerSpacer} />
        <Text style={[styles.headerTitle, { color: palette.text }]}>
          {t("settings.title")}
        </Text>
        <Pressable
          style={styles.doneWrap}
          onPress={() => router.back()}
          hitSlop={10}
        >
          <Text style={[styles.doneBtn, { color: palette.accent }]}>
            {t("common.done")}
          </Text>
        </Pressable>
      </View>

      <ScrollView contentContainerStyle={{ paddingBottom: insets.bottom + 32 }}>
        {/* 1. 顶部个人资料卡 */}
        <View style={[styles.profileCard, { backgroundColor: palette.card }]}>
          <Pressable style={styles.profileTap} onPress={openProfileEdit}>
            <View
              style={[
                styles.avatarWrap,
                { borderColor: palette.border, backgroundColor: palette.bgGrouped },
              ]}
            >
              <Image
                source={avatarUri ? { uri: avatarUri } : APP_LOGO}
                style={styles.avatarImg}
                resizeMode="cover"
              />
            </View>
            <Text style={[styles.profileName, { color: palette.text }]}>
              {profile.name}
            </Text>
            {profile.subtitle ? (
              <Text style={[styles.profileSub, { color: palette.textSecondary }]}>
                {profile.subtitle}
              </Text>
            ) : null}
          </Pressable>

          <Pressable
            style={[styles.manageBtn, { borderTopColor: palette.border }]}
            onPress={openProfileEdit}
          >
            <Text style={[styles.manageText, { color: palette.accent }]}>
              {t("settings.editProfileShort")}
            </Text>
          </Pressable>
        </View>

        {/* 2. 常规 */}
        <Text style={[styles.sectionHeader, { color: palette.textSecondary }]}>
          {t("settings.section.general")}
        </Text>
        <View style={[styles.groupCard, { backgroundColor: palette.card }]}>
          <SwitchRow
            label={t("settings.addTasksOnTop")}
            value={settings.addTasksOnTop}
            onValueChange={(v) => updateSettings({ addTasksOnTop: v })}
          />
          <SwitchRow
            label={t("settings.moveStarredToTop")}
            value={settings.moveStarredToTop}
            onValueChange={(v) => updateSettings({ moveStarredToTop: v })}
          />
          <SwitchRow
            label={t("settings.playCompletionSound")}
            value={settings.playCompletionSound}
            onValueChange={(v) => {
              updateSettings({ playCompletionSound: v });
              if (v) playMobileCompletionSound();
            }}
          />
          <SwitchRow
            label={t("settings.haptics")}
            value={settings.hapticsEnabled ?? true}
            onValueChange={(v) => {
              updateSettings({ hapticsEnabled: v });
              if (v) previewMobileHaptic();
            }}
          />
          <SwitchRow
            label={t("settings.confirmBeforeDelete")}
            value={settings.confirmBeforeDelete}
            onValueChange={(v) => updateSettings({ confirmBeforeDelete: v })}
          />
          <PickerValueRow
            mode="navigate"
            label={t("weekStart.label")}
            value={weekStartsOnLabel(settings.weekStartsOn, locale)}
            onPress={() => router.push("/settings/week-start")}
          />
          <PickerValueRow
            mode="navigate"
            divider="none"
            label={t("language.label")}
            value={languageLabel}
            onPress={() => router.push("/settings/language" as Href)}
          />
        </View>

        {/* 3. 主题 */}
        <Text style={[styles.sectionHeader, { color: palette.textSecondary }]}>
          {t("settings.section.theme")}
        </Text>
        <View style={[styles.groupCard, { backgroundColor: palette.card }]}>
          {THEME_OPTIONS.map((opt, idx) => {
            const selected = settings.theme === opt.value;
            const last = idx === THEME_OPTIONS.length - 1;
            return (
              <Pressable
                key={opt.value}
                style={[
                  styles.linkRow,
                  !last && { borderBottomColor: palette.border },
                  last && { borderBottomWidth: 0 },
                ]}
                onPress={() => updateSettings({ theme: opt.value })}
              >
                <Text style={[styles.rowLabel, { color: palette.text }]}>
                  {t(opt.labelKey)}
                </Text>
                {selected ? (
                  <Check size={19} color={palette.accent} strokeWidth={2.5} />
                ) : null}
              </Pressable>
            );
          })}
        </View>

        {/* 4. 智能列表 */}
        <Text style={[styles.sectionHeader, { color: palette.textSecondary }]}>
          {t("settings.section.smartLists")}
        </Text>
        <View style={[styles.groupCard, { backgroundColor: palette.card }]}>
          {SMART_LIST_ITEMS.map((item) => (
            <SwitchRow
              key={item.id}
              icon={<SmartListIcon id={item.id} color={item.color} />}
              label={t(item.labelKey)}
                value={settings.smartListVisibility?.[item.id] !== false}
                onValueChange={(v) =>
                  updateSettings({
                    smartListVisibility: {
                      ...settings.smartListVisibility,
                      [item.id]: v,
                    },
                  })
                }
            />
          ))}
          <SwitchRow
            label={t("settings.autoHideEmptySmartLists")}
            value={settings.autoHideEmptySmartLists}
            onValueChange={(v) => updateSettings({ autoHideEmptySmartLists: v })}
            last
          />
        </View>

        {/* 4.5 扩展功能（日历 / 日程 / 专注时段 / 清单标识色圆点） */}
        <Text style={[styles.sectionHeader, { color: palette.textSecondary }]}>
          {t("settings.section.features")}
        </Text>
        <View style={[styles.groupCard, { backgroundColor: palette.card }]}>
          <SwitchRow
            label={t("settings.feature.calendar")}
            value={settings.smartListVisibility?.calendar !== false}
            onValueChange={(v) =>
              updateSettings({
                smartListVisibility: {
                  ...settings.smartListVisibility,
                  calendar: v,
                },
              })
            }
          />
          <SwitchRow
            label={t("settings.feature.events")}
            value={settings.eventsEnabled !== false}
            onValueChange={(v) => updateSettings({ eventsEnabled: v })}
          />
          <SwitchRow
            label={t("settings.feature.timeblocks")}
            value={settings.timeblocksEnabled !== false}
            onValueChange={(v) => updateSettings({ timeblocksEnabled: v })}
          />
          <SwitchRow
            label={t("settings.feature.listAccentDots")}
            value={settings.showListAccentDots !== false}
            onValueChange={(v) => updateSettings({ showListAccentDots: v })}
            last
          />
        </View>

        <Text style={[styles.sectionHeader, { color: palette.textSecondary }]}>
          {t("settings.group.myDayRules")}
        </Text>
        <View style={[styles.groupCard, { backgroundColor: palette.card }]}>
          <SwitchRow
            label={t("settings.showDueTodayInMyDay")}
            value={settings.showDueTodayInMyDay}
            onValueChange={(v) => updateSettings({ showDueTodayInMyDay: v })}
          />
          <SwitchRow
            label={t("settings.showOverdueInMyDay")}
            value={settings.showOverdueInMyDay}
            onValueChange={(v) => updateSettings({ showOverdueInMyDay: v })}
          />
          <PickerValueRow
            mode="navigate"
            divider="none"
            label={t("settings.myDayRollover")}
            value={rolloverLabel}
            onPress={() => setRolloverSheetOpen(true)}
          />
        </View>

        {/* 5. 通知 */}
        <Text style={[styles.sectionHeader, { color: palette.textSecondary }]}>
          {t("settings.section.notifications")}
        </Text>
        <View style={[styles.groupCard, { backgroundColor: palette.card }]}>
          <SwitchRow
            icon={<Bell size={20} color={palette.textSecondary} />}
            label={t("date.reminder")}
            value={settings.reminderEnabled}
            onValueChange={(v) => void handleToggleReminder(v)}
          />
          <PickerValueRow
            mode="navigate"
            icon={<BellDot size={20} color={palette.textSecondary} />}
            divider={notifPerm === "denied" ? "bottom" : "none"}
            label={t("notifications.badgeLabel")}
            value={appBadgeModeLabel(settings.appBadgeMode, locale, true)}
            onPress={() => router.push("/settings/badge" as Href)}
          />
          {notifPerm === "denied" ? (
            <Pressable
              style={[styles.linkRow, { borderBottomWidth: 0 }]}
              onPress={() => void handlePermissionRowPress()}
            >
              <View style={styles.iconRowLeft}>
                <BellOff size={18} color={palette.danger} />
                <Text style={[styles.rowLabel, { color: palette.danger }]}>
                  {t("notifications.permissionDenied")}
                </Text>
              </View>
              <View style={styles.rowRight}>
                <Text style={{ color: palette.accent, fontSize: 15 }}>
                  {t("notifications.openSystemSettings")}
                </Text>
                <ChevronRight size={18} color={palette.textMuted} />
              </View>
            </Pressable>
          ) : null}
        </View>

        {/* 6. 同步与数据 */}
        <Text style={[styles.sectionHeader, { color: palette.textSecondary }]}>
          {t("settings.section.syncData")}
        </Text>
        <View style={[styles.groupCard, { backgroundColor: palette.card }]}>
          <Pressable
            style={[styles.syncRow, { borderBottomColor: palette.border }]}
            onPress={() => router.push("/sync")}
          >
            <Cloud size={18} color={palette.accent} />
            <View style={styles.syncTextWrap}>
              <Text style={[styles.rowTitle, { color: palette.text }]}>
                {t("sync.title")}
              </Text>
              <Text
                numberOfLines={1}
                style={[
                  styles.syncSub,
                  { color: sync.error ? palette.danger : palette.textSecondary },
                ]}
              >
                {syncSummary}
              </Text>
            </View>
            {hasWebdav ? (
              <Pressable
                style={[styles.syncPillBtn, { backgroundColor: palette.accent }]}
                disabled={sync.running}
                onPress={(e) => {
                  e.stopPropagation();
                  void syncNow();
                }}
              >
                {sync.running ? (
                  <ActivityIndicator size="small" color="#ffffff" />
                ) : (
                  <Text style={styles.syncPillText}>{t("settings.syncNowShort")}</Text>
                )}
              </Pressable>
            ) : null}
            <ChevronRight size={18} color={palette.textMuted} />
          </Pressable>

          <Pressable
            style={[styles.linkRow, { borderBottomColor: palette.border }]}
            onPress={() => router.push("/settings/agent-bridge" as Href)}
          >
            <View style={styles.iconRowLeft}>
              <Bot size={18} color={palette.textSecondary} />
              <Text style={[styles.rowLabel, { color: palette.text }]}>
                {t("agentGuide.title")}
              </Text>
            </View>
            <View style={styles.rowRight}>
              <Text
                style={{
                  color:
                    agentReadiness.status === "encrypted_unsupported"
                      ? palette.danger
                      : palette.textSecondary,
                  fontSize: 15,
                }}
              >
                {agentSummary}
              </Text>
              <ChevronRight size={18} color={palette.textMuted} />
            </View>
          </Pressable>

          <PickerValueRow
            mode="navigate"
            icon={<Clock size={20} color={palette.textSecondary} />}
            label={t("settings.autoPurge")}
            value={purgeLabel}
            onPress={() => router.push("/settings/auto-purge")}
          />

          {/* 本地备份导入导出（JSON / CSV） */}
          <View style={styles.backupGridWrap}>
            <View style={styles.aboutGridRow}>
              <Pressable
                style={[styles.aboutChip, { backgroundColor: palette.bgGrouped }]}
                disabled={dataBusy !== null}
                onPress={() => void handleExport("json")}
              >
                {dataBusy === "export-json" ? (
                  <ActivityIndicator size="small" color={palette.accent} />
                ) : (
                  <Download size={14} color={palette.textSecondary} />
                )}
                <Text style={[styles.aboutChipText, { color: palette.text }]}>
                  {t("settings.exportJson")}
                </Text>
              </Pressable>
              <Pressable
                style={[styles.aboutChip, { backgroundColor: palette.bgGrouped }]}
                disabled={dataBusy !== null}
                onPress={() => void handleExport("csv")}
              >
                {dataBusy === "export-csv" ? (
                  <ActivityIndicator size="small" color={palette.accent} />
                ) : (
                  <Download size={14} color={palette.textSecondary} />
                )}
                <Text style={[styles.aboutChipText, { color: palette.text }]}>
                  {t("settings.exportCsv")}
                </Text>
              </Pressable>
            </View>
            <View style={styles.aboutGridRow}>
              <Pressable
                style={[styles.aboutChip, { backgroundColor: palette.bgGrouped }]}
                disabled={dataBusy !== null}
                onPress={() => void handleImport("json")}
              >
                {dataBusy === "import-json" ? (
                  <ActivityIndicator size="small" color={palette.accent} />
                ) : (
                  <Upload size={14} color={palette.textSecondary} />
                )}
                <Text style={[styles.aboutChipText, { color: palette.text }]}>
                  {t("settings.importJson")}
                </Text>
              </Pressable>
              <Pressable
                style={[styles.aboutChip, { backgroundColor: palette.bgGrouped }]}
                disabled={dataBusy !== null}
                onPress={() => void handleImport("csv")}
              >
                {dataBusy === "import-csv" ? (
                  <ActivityIndicator size="small" color={palette.accent} />
                ) : (
                  <Upload size={14} color={palette.textSecondary} />
                )}
                <Text style={[styles.aboutChipText, { color: palette.text }]}>
                  {t("settings.importCsv")}
                </Text>
              </Pressable>
            </View>
          </View>
        </View>

        {/* 7. 关于 */}
        <Text style={[styles.sectionHeader, { color: palette.textSecondary }]}>
          {t("settings.section.about")}
        </Text>
        <View style={[styles.aboutCard, { backgroundColor: palette.card }]}>
          <View style={styles.aboutHead}>
            <Image source={APP_LOGO} style={styles.aboutLogo} resizeMode="cover" />
            <View style={{ flex: 1 }}>
              <Text style={[styles.aboutName, { color: palette.text }]}>
                To Do
              </Text>
              <Pressable onPress={handleVersionTap} hitSlop={6}>
                <Text style={[styles.aboutSub, { color: palette.textSecondary }]}>
                  {t("settings.aboutVersion", { version: APP_VERSION })}
                </Text>
              </Pressable>
            </View>
            <Pressable
              style={[
                styles.checkBtn,
                { borderColor: palette.border, backgroundColor: palette.bgGrouped },
              ]}
              disabled={checkingUpdate}
              onPress={() => void handleCheckUpdate()}
            >
              {checkingUpdate ? (
                <ActivityIndicator size="small" color={palette.accent} />
              ) : (
                <RefreshCw size={13} color={palette.text} />
              )}
              <Text style={{ color: palette.text, fontSize: 13, fontWeight: "500" }}>
                {checkingUpdate ? t("updater.checking") : t("settings.checkUpdate")}
              </Text>
            </Pressable>
          </View>

          {updateStatus ? (
            <Text
              style={{
                fontSize: 12.5,
                marginBottom: 8,
                color:
                  updateStatus.kind === "err"
                    ? palette.danger
                    : updateStatus.kind === "available"
                      ? palette.accent
                      : palette.textSecondary,
              }}
            >
              {updateStatus.text}
            </Text>
          ) : null}

          <View style={{ borderTopWidth: StyleSheet.hairlineWidth, borderTopColor: palette.border, marginBottom: 8 }}>
            <SwitchRow
              inset
              last={!(prereleaseUnlocked || settings.includePrereleaseUpdates)}
              label={t("settings.autoCheckUpdates")}
              value={settings.autoCheckUpdates}
              onValueChange={(v) => updateSettings({ autoCheckUpdates: v })}
            />
            {prereleaseUnlocked || settings.includePrereleaseUpdates ? (
              <SwitchRow
                inset
                last
                label={t("settings.includePrereleaseUpdates")}
                value={Boolean(settings.includePrereleaseUpdates)}
                onValueChange={(v) =>
                  updateSettings({ includePrereleaseUpdates: v })
                }
              />
            ) : null}
          </View>

          <View style={styles.aboutGrid}>
            <View style={styles.aboutGridRow}>
              <Pressable
                style={[styles.aboutChip, { backgroundColor: palette.bgGrouped }]}
                onPress={() => openExternal(REPO_URL)}
              >
                <ExternalLink size={14} color={palette.textSecondary} />
                <Text style={[styles.aboutChipText, { color: palette.text }]}>
                  {t("settings.githubRepo")}
                </Text>
              </Pressable>
              <Pressable
                style={[styles.aboutChip, { backgroundColor: palette.bgGrouped }]}
                onPress={() => openExternal(CHANGELOG_URL)}
              >
                <Sparkles size={14} color={palette.textSecondary} />
                <Text style={[styles.aboutChipText, { color: palette.text }]}>
                  {t("settings.changelog")}
                </Text>
              </Pressable>
            </View>
            <View style={styles.aboutGridRow}>
              <Pressable
                style={[styles.aboutChip, { backgroundColor: palette.bgGrouped }]}
                onPress={() => openExternal(BUG_REPORT_URL)}
              >
                <Info size={14} color={palette.textSecondary} />
                <Text style={[styles.aboutChipText, { color: palette.text }]}>
                  {t("settings.bugReport")}
                </Text>
              </Pressable>
              <Pressable
                style={[styles.aboutChip, { backgroundColor: palette.bgGrouped }]}
                onPress={() => openExternal(FEATURE_REQUEST_URL)}
              >
                <Lightbulb size={14} color={palette.textSecondary} />
                <Text style={[styles.aboutChipText, { color: palette.text }]}>
                  {t("settings.featureRequest")}
                </Text>
              </Pressable>
            </View>
            <Pressable
              style={[styles.aboutChip, { backgroundColor: palette.bgGrouped }]}
              onPress={() => void handleShareAppInfo()}
            >
              <Copy size={14} color={palette.textSecondary} />
              <Text style={[styles.aboutChipText, { color: palette.text }]}>
                {t("settings.copyVersionInfo")}
              </Text>
            </Pressable>
          </View>

          {starBannerVisible ? (
            <View
              style={[
                styles.starBanner,
                {
                  backgroundColor: palette.dark ? "#2b2517" : "#fff9e6",
                  borderColor: palette.dark ? "#4a3d1f" : "#f4e2a8",
                },
              ]}
            >
              <Star size={16} color="#eab308" fill="#eab308" />
              <Text
                style={[
                  styles.starText,
                  { color: palette.dark ? "#f5d67b" : "#7a5b00" },
                ]}
              >
                {t("settings.starBanner")}
              </Text>
              <Pressable
                style={[styles.starCta, { backgroundColor: palette.accent }]}
                onPress={() => openExternal(REPO_URL)}
              >
                <Text style={{ color: "#ffffff", fontSize: 12, fontWeight: "600" }}>
                  {t("settings.starCta")}
                </Text>
              </Pressable>
              <Pressable
                onPress={() => setStarBannerVisible(false)}
                hitSlop={8}
                accessibilityLabel={t("settings.closeNotice")}
              >
                <X size={15} color={palette.textMuted} />
              </Pressable>
            </View>
          ) : null}
        </View>
      </ScrollView>

      <ActionSheet
        visible={rolloverSheetOpen}
        title={t("settings.myDayRollover")}
        items={(["off", "prompt", "auto"] as MyDayRolloverMode[]).map((mode) => ({
          key: mode,
          label:
            mode === "auto"
              ? t("settings.myDayRolloverAuto")
              : mode === "prompt"
                ? t("settings.myDayRolloverPrompt")
                : t("settings.myDayRolloverOff"),
          accent: settings.myDayRollover === mode,
          onPress: () => updateSettings({ myDayRollover: mode }),
        }))}
        onClose={() => setRolloverSheetOpen(false)}
      />
    </View>
  );
}

const styles = StyleSheet.create({
  container: { flex: 1 },
  header: {
    flexDirection: "row",
    alignItems: "center",
    justifyContent: "space-between",
    paddingHorizontal: 18,
    paddingBottom: 14,
    borderBottomWidth: StyleSheet.hairlineWidth,
  },
  headerTitle: {
    fontSize: 17,
    fontWeight: "600",
  },
  headerSpacer: {
    width: 48,
  },
  doneWrap: {
    width: 48,
    alignItems: "flex-end",
  },
  doneBtn: {
    fontSize: 16,
    fontWeight: "600",
  },
  profileCard: {
    alignItems: "center",
    paddingTop: 22,
    marginBottom: 16,
  },
  profileTap: {
    alignItems: "center",
  },
  avatarWrap: {
    width: 72,
    height: 72,
    borderRadius: 36,
    borderWidth: StyleSheet.hairlineWidth,
    overflow: "hidden",
    marginBottom: 10,
  },
  avatarImg: {
    width: "100%",
    height: "100%",
  },
  profileName: {
    fontSize: 21,
    fontWeight: "600",
  },
  profileSub: {
    fontSize: 14,
    marginTop: 4,
  },
  manageBtn: {
    width: "100%",
    alignItems: "center",
    paddingVertical: 14,
    marginTop: 18,
    borderTopWidth: StyleSheet.hairlineWidth,
  },
  manageText: {
    fontSize: 16,
    fontWeight: "500",
  },
  sectionHeader: {
    fontSize: 13,
    fontWeight: "500",
    paddingHorizontal: 18,
    paddingBottom: 8,
    paddingTop: 6,
  },
  groupCard: {
    marginBottom: 16,
  },
  iconRowLeft: {
    flexDirection: "row",
    alignItems: "center",
    gap: 12,
    flex: 1,
    paddingRight: 12,
  },
  linkRow: {
    flexDirection: "row",
    alignItems: "center",
    justifyContent: "space-between",
    minHeight: 52,
    paddingHorizontal: 20,
    paddingVertical: 12,
    borderBottomWidth: StyleSheet.hairlineWidth,
  },
  rowLabel: {
    fontSize: 16,
    flex: 1,
    paddingRight: 10,
  },
  rowTitle: {
    fontSize: 16,
  },
  rowRight: {
    flexDirection: "row",
    alignItems: "center",
    gap: 4,
  },
  syncRow: {
    flexDirection: "row",
    alignItems: "center",
    gap: 12,
    paddingHorizontal: 18,
    paddingVertical: 13,
    borderBottomWidth: StyleSheet.hairlineWidth,
  },
  syncTextWrap: {
    flex: 1,
    gap: 2,
  },
  syncSub: {
    fontSize: 12.5,
  },
  syncPillBtn: {
    paddingHorizontal: 12,
    paddingVertical: 6,
    borderRadius: 8,
    minWidth: 52,
    alignItems: "center",
  },
  syncPillText: {
    color: "#ffffff",
    fontSize: 13,
    fontWeight: "600",
  },
  aboutCard: {
    padding: 16,
    gap: 14,
    marginBottom: 16,
  },
  aboutHead: {
    flexDirection: "row",
    alignItems: "center",
    gap: 12,
  },
  aboutLogo: {
    width: 44,
    height: 44,
    borderRadius: 10,
  },
  aboutName: {
    fontSize: 16.5,
    fontWeight: "600",
  },
  aboutSub: {
    fontSize: 13,
    marginTop: 2,
  },
  checkBtn: {
    flexDirection: "row",
    alignItems: "center",
    gap: 5,
    paddingHorizontal: 10,
    paddingVertical: 7,
    borderRadius: 8,
    borderWidth: StyleSheet.hairlineWidth,
  },
  aboutGrid: {
    gap: 8,
  },
  backupGridWrap: {
    paddingHorizontal: 14,
    paddingVertical: 12,
    gap: 8,
  },
  aboutGridRow: {
    flexDirection: "row",
    gap: 8,
  },
  aboutChip: {
    flex: 1,
    flexDirection: "row",
    alignItems: "center",
    justifyContent: "center",
    gap: 6,
    paddingVertical: 10,
    borderRadius: 9,
  },
  aboutChipText: {
    fontSize: 13.5,
    fontWeight: "500",
  },
  starBanner: {
    flexDirection: "row",
    alignItems: "center",
    gap: 8,
    paddingHorizontal: 12,
    paddingVertical: 10,
    borderRadius: 10,
    borderWidth: 1,
  },
  starText: {
    flex: 1,
    fontSize: 13,
    fontWeight: "500",
  },
  starCta: {
    paddingHorizontal: 9,
    paddingVertical: 5,
    borderRadius: 7,
  },
});
