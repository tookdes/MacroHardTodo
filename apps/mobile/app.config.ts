import type { ExpoConfig } from "expo/config";

const config: ExpoConfig = {
  name: "MacroHard Todo",
  slug: "macrohard-todo",
  version: "0.4.4-beta.1",
  orientation: "portrait",
  scheme: "macrohardtodo",
  userInterfaceStyle: "automatic",
  icon: "./assets/icon.png",
  ios: {
    buildNumber: "6",
    bundleIdentifier: "com.macrohardtodo.app",
    supportsTablet: true,
    // Omit App Group entitlements until an iOS widget extension exists with a paid
    // developer account; free-account sideloading rejects unstripped App Groups.
    infoPlist: {
      CFBundleDevelopmentRegion: "en",
      CFBundleLocalizations: ["en", "zh-Hans"],
    },
  },
  android: {
    package: "com.macrohardtodo.app",
    versionCode: 6,
    adaptiveIcon: {
      foregroundImage: "./assets/adaptive-icon.png",
      backgroundColor: "#ffffff",
    },
    permissions: [
      "POST_NOTIFICATIONS",
      "SCHEDULE_EXACT_ALARM",
      "USE_EXACT_ALARM",
    ],
  },
  plugins: [
    "expo-router",
    "expo-secure-store",
    [
      "expo-notifications",
      {
        color: "#2564cf",
      },
    ],
    [
      "expo-splash-screen",
      {
        image: "./assets/splash-icon.png",
        imageWidth: 180,
        resizeMode: "contain",
        backgroundColor: "#ffffff",
      },
    ],
    [
      "expo-image-picker",
      {
        photosPermission: "允许 MacroHard Todo 访问相册以更换头像、自定义背景或添加任务附件",
        cameraPermission: "允许 MacroHard Todo 使用相机拍摄任务附件照片",
      },
    ],
    "expo-document-picker",
    "expo-background-task",
    [
      "expo-audio",
      {
        microphonePermission: false,
        recordAudioAndroid: false,
        enableBackgroundPlayback: false,
        enableBackgroundRecording: false,
      },
    ],
    "./plugins/withAndroidProguardRules",
    "./plugins/withAndroidTodoWidget",
    "./plugins/withAndroidCmakeVersion",
    "./plugins/withAndroidBuildOptimization",
  ],
  experiments: {
    typedRoutes: true,
  },
};

export default config;
