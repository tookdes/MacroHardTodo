import { useMemo, useState } from "react";
import {
  Image,
  KeyboardAvoidingView,
  Platform,
  Pressable,
  ScrollView,
  StyleSheet,
  Text,
  View,
} from "react-native";
import { AppTextInput } from "../../src/components/AppTextInput";
import { router } from "expo-router";
import { useSafeAreaInsets } from "react-native-safe-area-context";
import { Camera, ChevronLeft, Image as ImageIcon, Trash2 } from "lucide-react-native";
import { profileDisplay, resolveProfile } from "@macrohard-todo/core";
import { ActionSheet, type ActionSheetItem } from "../../src/components/ActionSheet";
import { useAvatar } from "../../src/hooks/useAvatar";
import { useI18n } from "../../src/hooks/useI18n";
import { useMobileStore } from "../../src/store/useMobileStore";
import { APP_LOGO } from "../../src/theme/backgrounds";
import { usePalette } from "../../src/theme/colors";

export default function EditProfileScreen() {
  const insets = useSafeAreaInsets();
  const palette = usePalette();
  const { t } = useI18n();
  const db = useMobileStore((s) => s.db);
  const updateProfile = useMobileStore((s) => s.updateProfile);
  const { avatarUri, hasCustomAvatar, pickAvatar, clearAvatar } = useAvatar();

  const initial = useMemo(() => resolveProfile(db), [db]);
  const [nameDraft, setNameDraft] = useState(initial.name ?? "");
  const [subDraft, setSubDraft] = useState(initial.subtitle ?? "");
  const [avatarSheetOpen, setAvatarSheetOpen] = useState(false);

  const preview = useMemo(
    () =>
      profileDisplay({
        profileName: nameDraft.trim() || undefined,
        profileSubtitle: subDraft.trim() || undefined,
        webdavUser: db.settings.webdavUser,
      }),
    [db.settings.webdavUser, nameDraft, subDraft],
  );

  const hasCustomValue =
    nameDraft.trim().length > 0 ||
    subDraft.trim().length > 0 ||
    hasCustomAvatar;

  const saveProfile = () => {
    updateProfile({
      name: nameDraft.trim() || undefined,
      subtitle: subDraft.trim() || undefined,
    });
    router.back();
  };

  const resetToDefault = () => {
    setNameDraft("");
    setSubDraft("");
    if (hasCustomAvatar) {
      clearAvatar();
    }
  };

  const onAvatarPress = () => {
    if (hasCustomAvatar) {
      setAvatarSheetOpen(true);
    } else {
      void pickAvatar();
    }
  };

  const avatarActions: ActionSheetItem[] = [
    {
      key: "pick",
      label: t("settings.pickFromAlbum"),
      icon: <ImageIcon size={18} color={palette.text} />,
      onPress: () => void pickAvatar(),
    },
    {
      key: "clear",
      label: t("settings.resetAvatar"),
      icon: <Trash2 size={18} color={palette.danger} />,
      danger: true,
      onPress: clearAvatar,
    },
  ];

  return (
    <View style={[styles.container, { backgroundColor: palette.bgGrouped }]}>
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
        <Pressable
          style={styles.leftBtn}
          onPress={() => router.back()}
          hitSlop={10}
          accessibilityLabel={t("settings.backToSettingsAria")}
        >
          <ChevronLeft size={24} color={palette.accent} />
        </Pressable>
        <Text style={[styles.headerTitle, { color: palette.text }]}>
          {t("settings.editProfileShort")}
        </Text>
        <Pressable style={styles.rightBtn} onPress={saveProfile} hitSlop={10}>
          <Text style={[styles.saveText, { color: palette.accent }]}>
            {t("common.save")}
          </Text>
        </Pressable>
      </View>

      <KeyboardAvoidingView
        style={{ flex: 1 }}
        behavior="padding"
      >
        <ScrollView
          keyboardShouldPersistTaps="handled"
          contentContainerStyle={[
            styles.content,
            { paddingBottom: insets.bottom + 32 },
          ]}
        >
          {/* 头像 + 实时预览 */}
          <View style={styles.previewWrap}>
            <Pressable
              style={styles.avatarTouch}
              onPress={onAvatarPress}
              accessibilityLabel={t("settings.changeAvatar")}
            >
              <View
                style={[
                  styles.avatarWrap,
                  {
                    borderColor: palette.border,
                    backgroundColor: palette.card,
                  },
                ]}
              >
                <Image
                  source={avatarUri ? { uri: avatarUri } : APP_LOGO}
                  style={styles.avatarImg}
                  resizeMode="cover"
                />
              </View>
              <View
                style={[
                  styles.cameraBadge,
                  {
                    backgroundColor: palette.accent,
                    borderColor: palette.bgGrouped,
                  },
                ]}
              >
                <Camera size={12} color="#ffffff" />
              </View>
            </Pressable>

            <Pressable onPress={onAvatarPress} hitSlop={8}>
              <Text style={[styles.changeAvatarText, { color: palette.accent }]}>
                {t("settings.changeAvatar")}
              </Text>
            </Pressable>

            <Text style={[styles.previewName, { color: palette.text }]}>
              {preview.name}
            </Text>
            {preview.subtitle ? (
              <Text
                style={[styles.previewSub, { color: palette.textSecondary }]}
              >
                {preview.subtitle}
              </Text>
            ) : null}
          </View>

          {/* 通栏表单卡片 */}
          <View
            style={[
              styles.listCard,
              {
                backgroundColor: palette.card,
                borderTopColor: palette.border,
                borderBottomColor: palette.border,
              },
            ]}
          >
            <View
              style={[
                styles.fieldRow,
                {
                  borderBottomColor: palette.border,
                  borderBottomWidth: StyleSheet.hairlineWidth,
                },
              ]}
            >
              <Text style={[styles.fieldLabel, { color: palette.text }]}>
                {t("settings.profileName")}
              </Text>
              <AppTextInput
                value={nameDraft}
                onChangeText={setNameDraft}
                placeholder="To Do"
                placeholderTextColor={palette.textMuted}
                clearButtonMode="while-editing"
                returnKeyType="next"
                style={[styles.fieldInput, { color: palette.text }]}
              />
            </View>

            <View style={styles.fieldRow}>
              <Text style={[styles.fieldLabel, { color: palette.text }]}>
                {t("settings.subtitle")}
              </Text>
              <AppTextInput
                value={subDraft}
                onChangeText={setSubDraft}
                placeholder={t("settings.optional")}
                placeholderTextColor={palette.textMuted}
                clearButtonMode="while-editing"
                returnKeyType="done"
                onSubmitEditing={saveProfile}
                style={[styles.fieldInput, { color: palette.text }]}
              />
            </View>
          </View>

          {hasCustomValue ? (
            <View
              style={[
                styles.listCard,
                styles.resetCard,
                {
                  backgroundColor: palette.card,
                  borderTopColor: palette.border,
                  borderBottomColor: palette.border,
                },
              ]}
            >
              <Pressable
                style={({ pressed }) => [
                  styles.resetBtn,
                  pressed && { backgroundColor: palette.bgGrouped },
                ]}
                onPress={resetToDefault}
              >
                <Text style={[styles.resetText, { color: palette.danger }]}>
                  {t("settings.resetProfile")}
                </Text>
              </Pressable>
            </View>
          ) : null}
        </ScrollView>
      </KeyboardAvoidingView>

      <ActionSheet
        visible={avatarSheetOpen}
        title={t("settings.changeAvatar")}
        items={avatarActions}
        onClose={() => setAvatarSheetOpen(false)}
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
    paddingHorizontal: 14,
    paddingBottom: 14,
    borderBottomWidth: StyleSheet.hairlineWidth,
  },
  leftBtn: {
    width: 48,
    alignItems: "flex-start",
  },
  headerTitle: {
    fontSize: 17,
    fontWeight: "600",
  },
  rightBtn: {
    width: 48,
    alignItems: "flex-end",
  },
  saveText: {
    fontSize: 16,
    fontWeight: "600",
  },
  content: {
    paddingTop: 24,
  },
  previewWrap: {
    alignItems: "center",
    paddingHorizontal: 20,
    marginBottom: 24,
  },
  avatarTouch: {
    position: "relative",
    marginBottom: 8,
  },
  avatarWrap: {
    width: 76,
    height: 76,
    borderRadius: 38,
    overflow: "hidden",
    borderWidth: StyleSheet.hairlineWidth,
  },
  avatarImg: {
    width: "100%",
    height: "100%",
  },
  cameraBadge: {
    position: "absolute",
    right: -1,
    bottom: -1,
    width: 24,
    height: 24,
    borderRadius: 12,
    borderWidth: 2,
    alignItems: "center",
    justifyContent: "center",
  },
  changeAvatarText: {
    fontSize: 14,
    fontWeight: "500",
    marginBottom: 10,
  },
  previewName: {
    fontSize: 18,
    fontWeight: "600",
  },
  previewSub: {
    fontSize: 13,
    marginTop: 3,
  },
  listCard: {
    borderTopWidth: StyleSheet.hairlineWidth,
    borderBottomWidth: StyleSheet.hairlineWidth,
  },
  fieldRow: {
    flexDirection: "row",
    alignItems: "center",
    paddingHorizontal: 20,
    minHeight: 50,
    gap: 12,
  },
  fieldLabel: {
    width: 72,
    fontSize: 16,
  },
  fieldInput: {
    flex: 1,
    fontSize: 16,
    paddingVertical: 12,
  },
  resetCard: {
    marginTop: 24,
  },
  resetBtn: {
    alignItems: "center",
    justifyContent: "center",
    paddingVertical: 14,
  },
  resetText: {
    fontSize: 16,
    fontWeight: "500",
  },
});
