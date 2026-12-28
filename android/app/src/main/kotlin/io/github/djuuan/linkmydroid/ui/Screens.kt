package io.github.djuuan.linkmydroid.ui

import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import android.widget.Toast
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.ui.res.painterResource
import io.github.djuuan.linkmydroid.R
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.Article
import androidx.compose.material.icons.filled.BatteryChargingFull
import androidx.compose.material.icons.filled.BatteryStd
import androidx.compose.material.icons.filled.Cast
import androidx.compose.material.icons.filled.Cloud
import androidx.compose.material.icons.filled.ContentCopy
import androidx.compose.material.icons.filled.ContentPaste
import androidx.compose.material.icons.filled.ContentPasteGo
import androidx.compose.material.icons.filled.DeleteOutline
import androidx.compose.material.icons.filled.Dns
import androidx.compose.material.icons.filled.Download
import androidx.compose.material.icons.filled.Folder
import androidx.compose.material.icons.filled.Info
import androidx.compose.material.icons.filled.LinkOff
import androidx.compose.material.icons.filled.Lock
import androidx.compose.material.icons.filled.LockClock
import androidx.compose.material.icons.filled.MusicNote
import androidx.compose.material.icons.filled.Notifications
import androidx.compose.material.icons.filled.Palette
import androidx.compose.material.icons.filled.PhotoLibrary
import androidx.compose.material.icons.filled.QrCodeScanner
import androidx.compose.material.icons.filled.Sensors
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material.icons.filled.Sms
import androidx.compose.material.icons.filled.Upload
import androidx.compose.material.icons.filled.UploadFile
import androidx.compose.material.icons.filled.Wifi
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.FilterChip
import androidx.compose.material3.Icon
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.content.ContextCompat
import io.github.djuuan.linkmydroid.BuildConfig
import io.github.djuuan.linkmydroid.protocol.PairingConfig
import io.github.djuuan.linkmydroid.protocol.sha256Hex
import io.github.djuuan.linkmydroid.service.LinkForegroundService
import io.github.djuuan.linkmydroid.service.MacStatusSnapshot
import io.github.djuuan.linkmydroid.service.NotificationMirrorService
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.compose.runtime.DisposableEffect
import io.github.djuuan.linkmydroid.storage.MirrorSettings
import io.github.djuuan.linkmydroid.storage.SecurePrefs
import io.github.djuuan.linkmydroid.transport.TransportRoute
import io.github.djuuan.linkmydroid.ui.theme.AccentOption
import io.github.djuuan.linkmydroid.ui.theme.StatusPalette
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.launch

private enum class AppRoute {
    HOME,
    FILES,
    CLIPBOARD,
    SETTINGS,
    APPEARANCE,
    NOTIFICATIONS,
    ADB_SETUP,
    RELAY,
    LOGS,
    ABOUT,
    QR_SCAN
}

@Composable
fun LinkMyDroidRoot(
    initialPairUri: String? = null,
    onAppearanceChanged: (String, String) -> Unit = { _, _ -> }
) {
    val context = LocalContext.current
    val prefs = remember { SecurePrefs(context) }
    var pairing by remember { mutableStateOf(prefs.loadPairing()) }
    var settings by remember { mutableStateOf(prefs.loadSettings()) }
    val backStack = remember { mutableStateListOf(AppRoute.HOME) }
    val currentRoute = backStack.lastOrNull() ?: AppRoute.HOME
    // Any web page can open a pairing link, so it waits here until the user agrees.
    var linkAnswered by rememberSaveable { mutableStateOf(false) }
    val linkedPairing = remember(initialPairUri) { initialPairUri?.let(PairingConfig::parseQrUri) }

    fun push(route: AppRoute) {
        if (backStack.lastOrNull() != route) backStack.add(route)
    }

    fun pop() {
        if (backStack.size > 1) backStack.removeAt(backStack.lastIndex)
    }

    fun saveSettings(next: MirrorSettings) {
        settings = next
        prefs.saveSettings(next)
        onAppearanceChanged(next.themeMode, next.accentColor)
        LinkForegroundService.activeService?.reloadConfiguration()
    }

    val notifPermLauncher = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) {}
    LaunchedEffect(Unit) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            ContextCompat.checkSelfPermission(context, Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
        ) {
            notifPermLauncher.launch(Manifest.permission.POST_NOTIFICATIONS)
        }
        LinkForegroundService.start(context)
    }

    if (linkedPairing != null && !linkAnswered) {
        PairLinkSheet(
            incoming = linkedPairing,
            currentMacName = pairing?.macName,
            onPair = {
                linkAnswered = true
                prefs.savePairing(linkedPairing)
                pairing = linkedPairing
                LinkForegroundService.start(context)
                LinkForegroundService.activeService?.applyPairing(linkedPairing)
            },
            onCancel = { linkAnswered = true }
        )
    }

    BackHandler(enabled = backStack.size > 1) { pop() }

    Surface(
        modifier = Modifier.fillMaxSize(),
        color = MaterialTheme.colorScheme.background
    ) {
        Box(modifier = Modifier.fillMaxSize().statusBarsPadding()) {
            if (pairing == null && currentRoute != AppRoute.QR_SCAN) {
                PairOnboardingScreen(
                    onStartScan = { push(AppRoute.QR_SCAN) },
                    onManualPaired = { cfg ->
                        prefs.savePairing(cfg)
                        pairing = cfg
                        LinkForegroundService.start(context)
                        LinkForegroundService.activeService?.applyPairing(cfg)
                    }
                )
            } else {
                when (currentRoute) {
                    AppRoute.QR_SCAN -> QrScanScreen(
                        onPaired = { cfg ->
                            prefs.savePairing(cfg)
                            pairing = cfg
                            LinkForegroundService.start(context)
                            LinkForegroundService.activeService?.applyPairing(cfg)
                            backStack.clear()
                            backStack.add(AppRoute.HOME)
                            Toast.makeText(context, "Paired with ${cfg.macName}", Toast.LENGTH_SHORT).show()
                        },
                        onBack = { pop() }
                    )
                    AppRoute.HOME -> HomeScreen(
                        pairing = pairing!!,
                        settings = settings,
                        onOpenSettings = { push(AppRoute.SETTINGS) },
                        onOpenFiles = { push(AppRoute.FILES) },
                        onOpenClipboard = { push(AppRoute.CLIPBOARD) }
                    )
                    AppRoute.FILES -> FilesScreen(onBack = { pop() })
                    AppRoute.CLIPBOARD -> ClipboardScreen(onBack = { pop() })
                    AppRoute.SETTINGS -> SettingsMainScreen(
                        settings = settings,
                        onUpdateSettings = ::saveSettings,
                        onNavigate = ::push,
                        onUnpair = {
                            prefs.clearPairing()
                            pairing = null
                            LinkForegroundService.activeService?.reloadConfiguration()
                            backStack.clear()
                            backStack.add(AppRoute.HOME)
                        },
                        onBack = { pop() }
                    )
                    AppRoute.APPEARANCE -> AppearanceScreen(
                        settings = settings,
                        onUpdateSettings = ::saveSettings,
                        onBack = { pop() }
                    )
                    AppRoute.NOTIFICATIONS -> NotificationsSettingsScreen(
                        settings = settings,
                        onUpdateSettings = ::saveSettings,
                        onBack = { pop() }
                    )
                    AppRoute.ADB_SETUP -> AutomaticCaptureScreen(
                        settings = settings,
                        onUpdateSettings = ::saveSettings,
                        onBack = { pop() }
                    )
                    AppRoute.RELAY -> RelayConfigScreen(
                        settings = settings,
                        onUpdateSettings = ::saveSettings,
                        onBack = { pop() }
                    )
                    AppRoute.LOGS -> LogsScreen(onBack = { pop() })
                    AppRoute.ABOUT -> AboutScreen(onBack = { pop() })
                }
            }
        }
    }
}

// MARK: - Unpaired Onboarding Screen

@Composable
private fun PairOnboardingScreen(
    onStartScan: () -> Unit,
    onManualPaired: (PairingConfig) -> Unit
) {
    var manualUri by remember { mutableStateOf("") }
    var showManual by remember { mutableStateOf(false) }
    var err by remember { mutableStateOf<String?>(null) }
    val cs = MaterialTheme.colorScheme

    Column(
        modifier = Modifier
            .fillMaxSize()
            .verticalScroll(rememberScrollState())
            .padding(24.dp),
        verticalArrangement = Arrangement.Center,
        horizontalAlignment = Alignment.CenterHorizontally
    ) {
        Surface(
            color = androidx.compose.ui.graphics.Color.White,
            shape = RoundedCornerShape(24.dp),
            shadowElevation = 2.dp,
            modifier = Modifier.size(84.dp)
        ) {
            Image(
                painter = painterResource(R.drawable.ic_launcher_foreground),
                contentDescription = "LinkMyDroid",
                modifier = Modifier.fillMaxSize().padding(4.dp)
            )
        }
        Spacer(Modifier.height(20.dp))
        Text("Pair your device", style = MaterialTheme.typography.headlineMedium, fontWeight = FontWeight.SemiBold)
        Spacer(Modifier.height(6.dp))
        Text(
            "Sync your clipboard, files, notifications, photos, and controls directly with your Mac.",
            style = MaterialTheme.typography.bodyMedium,
            color = cs.onSurfaceVariant
        )
        Spacer(Modifier.height(24.dp))

        Surface(color = cs.surfaceContainer, shape = RoundedCornerShape(28.dp), modifier = Modifier.fillMaxWidth()) {
            Column(modifier = Modifier.padding(20.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
                StepLine("1", "Open LinkMyDroid on your Mac and click Pair Phone (or Pairing QR).")
                StepLine("2", "Scan the QR code with this phone. Both devices connect over your Wi-Fi.")
            }
        }
        Spacer(Modifier.height(24.dp))

        Button(
            onClick = onStartScan,
            shape = RoundedCornerShape(24.dp),
            modifier = Modifier.fillMaxWidth().height(52.dp)
        ) {
            Icon(Icons.Default.QrCodeScanner, contentDescription = null)
            Spacer(Modifier.width(8.dp))
            Text("Scan QR code", fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
        }

        Spacer(Modifier.height(8.dp))
        TextButton(onClick = { showManual = !showManual }) {
            Text(if (showManual) "Hide manual URI" else "Or enter pairing URI manually")
        }

        if (showManual) {
            OutlinedTextField(
                value = manualUri,
                onValueChange = { manualUri = it },
                label = { Text("linkmydroid://pair?…") },
                modifier = Modifier.fillMaxWidth(),
                singleLine = true
            )
            Spacer(Modifier.height(8.dp))
            FilledTonalButton(
                onClick = {
                    val parsed = PairingConfig.parseQrUri(manualUri)
                    if (parsed != null) onManualPaired(parsed) else err = "Invalid LinkMyDroid pairing URI"
                },
                modifier = Modifier.fillMaxWidth()
            ) { Text("Pair") }
            err?.let { Text(it, color = cs.error, style = MaterialTheme.typography.bodySmall) }
        }
    }
}

@Composable
private fun StepLine(num: String, text: String) {
    val cs = MaterialTheme.colorScheme
    Row(verticalAlignment = Alignment.Top, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Box(
            modifier = Modifier.size(28.dp).clip(CircleShape).background(cs.primaryContainer),
            contentAlignment = Alignment.Center
        ) {
            Text(num, style = MaterialTheme.typography.labelLarge, fontWeight = FontWeight.Bold, color = cs.onPrimaryContainer)
        }
        Text(text, style = MaterialTheme.typography.bodyMedium, color = cs.onSurface, modifier = Modifier.padding(top = 3.dp))
    }
}

// MARK: - Home Screen (Expressive Material 3)

@Composable
private fun HomeScreen(
    pairing: PairingConfig,
    settings: MirrorSettings,
    onOpenSettings: () -> Unit,
    onOpenFiles: () -> Unit,
    onOpenClipboard: () -> Unit
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val svc = LinkForegroundService.activeService
    val route by (svc?.route ?: MutableStateFlow(TransportRoute.DISCONNECTED)).collectAsState()
    val macStatus by (svc?.macStatus ?: MutableStateFlow(MacStatusSnapshot())).collectAsState()
    val clips by (svc?.clipboard?.history ?: MutableStateFlow(emptyList())).collectAsState()
    val transfers by (svc?.files?.transfers ?: MutableStateFlow(emptyList())).collectAsState()

    val connected = route != TransportRoute.DISCONNECTED
    var lockedFeedback by remember { mutableStateOf(false) }
    var clipFeedback by remember { mutableStateOf(false) }

    val stats = buildList {
        if (connected) {
            add(
                StatTileModel(
                    icon = if (route == TransportRoute.LAN) Icons.Default.Wifi else Icons.Default.Cloud,
                    value = if (route == TransportRoute.LAN) "LAN" else "Relay",
                    label = "Transport"
                )
            )
            if (macStatus.batteryLevel >= 0) {
                add(
                    StatTileModel(
                        icon = if (macStatus.isCharging) Icons.Default.BatteryChargingFull else Icons.Default.BatteryStd,
                        value = "${macStatus.batteryLevel}%",
                        label = if (macStatus.isCharging) "Charging" else "Battery",
                        accent = macStatus.isCharging
                    )
                )
            }
            if (settings.bleBeaconEnabled) {
                add(StatTileModel(icon = Icons.Default.Sensors, value = "Beacon", label = "Auto-lock"))
            }
        }
    }

    val sending = transfers.any { it.status == "In Progress" || it.status == "Pending" }
    val filesHint = when {
        sending -> "Sending…"
        transfers.isEmpty() -> "Send files or a folder"
        else -> "${transfers.size} transfer${if (transfers.size == 1) "" else "s"}"
    }
    val latestClip = clips.firstOrNull()?.text?.replace("\n", " ")?.take(42) ?: "No items received yet"

    Column(
        modifier = Modifier
            .fillMaxSize()
            .verticalScroll(rememberScrollState())
            .padding(horizontal = 16.dp)
            .padding(bottom = 24.dp),
        verticalArrangement = Arrangement.spacedBy(16.dp)
    ) {
        // Top bar: Title + 48dp circular Settings button
        Row(
            modifier = Modifier.fillMaxWidth().height(64.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            Text(
                text = "LinkMyDroid",
                style = MaterialTheme.typography.titleLarge,
                fontSize = 22.sp,
                fontWeight = FontWeight.Medium,
                color = MaterialTheme.colorScheme.onSurface,
                modifier = Modifier.weight(1f)
            )
            Surface(
                color = MaterialTheme.colorScheme.surfaceContainer,
                shape = CircleShape,
                modifier = Modifier.size(48.dp).clip(CircleShape).clickable(onClick = onOpenSettings)
            ) {
                Box(contentAlignment = Alignment.Center) {
                    Icon(Icons.Default.Settings, contentDescription = "Settings", tint = MaterialTheme.colorScheme.onSurface)
                }
            }
        }

        // Hero StatusCard
        HeroStatusCard(
            macName = macStatus.deviceName.ifEmpty { pairing.macName },
            connected = connected,
            statusLabel = if (connected) "Connected" else "Waiting…",
            statusDotColor = if (connected) StatusPalette.Online else StatusPalette.Warn,
            stats = stats
        )

        // 2-Column Quick Action Tiles
        Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            QuickActionTile(
                icon = Icons.Default.Lock,
                label = if (lockedFeedback) "Mac Locked" else "Lock Mac",
                enabled = connected,
                done = lockedFeedback,
                filledPrimary = true,
                onClick = {
                    svc?.lockMacNow()
                    lockedFeedback = true
                    scope.launch {
                        delay(1500)
                        lockedFeedback = false
                    }
                }
            )
            QuickActionTile(
                icon = Icons.Default.ContentPasteGo,
                label = if (clipFeedback) "Sent Clip" else "Send Clip",
                enabled = connected,
                done = clipFeedback,
                onClick = {
                    val sent = svc?.clipboard?.sendCurrentClipboardNow() == true
                    if (sent) {
                        clipFeedback = true
                        scope.launch {
                            delay(1500)
                            clipFeedback = false
                        }
                    } else {
                        Toast.makeText(context, "Clipboard is empty", Toast.LENGTH_SHORT).show()
                    }
                }
            )
        }

        // Connected Files + Clipboard Group
        Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
            GroupedActionRow(
                index = 0,
                count = 2,
                icon = Icons.Default.Folder,
                label = "Files",
                hint = filesHint,
                tone = BadgeTone.PRIMARY,
                onClick = onOpenFiles
            )
            GroupedActionRow(
                index = 1,
                count = 2,
                icon = Icons.Default.ContentPaste,
                label = "Clipboard",
                hint = latestClip,
                tone = BadgeTone.PRIMARY,
                onClick = onOpenClipboard
            )
        }
    }
}

// MARK: - Files Screen

@Composable
private fun FilesScreen(onBack: () -> Unit) {
    val context = LocalContext.current
    val svc = LinkForegroundService.activeService
    val route by (svc?.route ?: MutableStateFlow(TransportRoute.DISCONNECTED)).collectAsState()
    val transfers by (svc?.files?.transfers ?: MutableStateFlow(emptyList())).collectAsState()
    val connected = route != TransportRoute.DISCONNECTED

    val filePicker = rememberLauncherForActivityResult(ActivityResultContracts.OpenMultipleDocuments()) { uris ->
        uris.forEach { svc?.files?.sendUri(it) }
        if (uris.isNotEmpty()) Toast.makeText(context, "Sending ${uris.size} file(s)…", Toast.LENGTH_SHORT).show()
    }

    Column(modifier = Modifier.fillMaxSize()) {
        ScreenTopBar(title = "Files", onBack = onBack)
        Column(modifier = Modifier.fillMaxSize().padding(horizontal = 16.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
            Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                QuickActionTile(
                    icon = Icons.Default.UploadFile,
                    label = "Send files",
                    enabled = connected,
                    filledPrimary = true,
                    onClick = { filePicker.launch(arrayOf("*/*")) }
                )
                QuickActionTile(
                    icon = Icons.Default.Cast,
                    label = "Downloads",
                    enabled = true,
                    onClick = { Toast.makeText(context, "Received files save to Downloads/LinkMyDroid", Toast.LENGTH_SHORT).show() }
                )
            }

            if (transfers.isEmpty()) {
                EmptyPlaceholder(
                    icon = Icons.Default.Folder,
                    title = "No transfers yet",
                    subtitle = "Send files from here, share from any app, or drop files onto LinkMyDroid on your Mac."
                )
            } else {
                LazyColumn(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    itemsIndexed(transfers, key = { _, item -> item.id }) { idx, item ->
                        val shape = groupRowShape(idx, transfers.size)
                        Surface(
                            color = MaterialTheme.colorScheme.surfaceContainer,
                            shape = shape,
                            modifier = Modifier.fillMaxWidth().clip(shape).clickable {
                                if (item.status == "In Progress" || item.status == "Pending") {
                                    svc?.files?.cancel(item.id)
                                }
                            }
                        ) {
                            Column(modifier = Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                                    IconCircleBadge(
                                        icon = if (item.sending) Icons.Default.Upload else Icons.Default.Download,
                                        tone = if (item.sending) BadgeTone.PRIMARY else BadgeTone.TERTIARY
                                    )
                                    Column(modifier = Modifier.weight(1f)) {
                                        Text(item.fileName, style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.Medium, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                        Text(
                                            "${if (item.sending) "To your Mac" else "From your Mac"} · ${item.status}",
                                            style = MaterialTheme.typography.bodySmall,
                                            color = MaterialTheme.colorScheme.onSurfaceVariant
                                        )
                                    }
                                    if (item.status == "In Progress") {
                                        Text("${(item.progress * 100).toInt()}%", style = MaterialTheme.typography.labelMedium)
                                    }
                                }
                                if (item.status == "In Progress" || item.status == "Pending") {
                                    LinearProgressIndicator(progress = { item.progress }, modifier = Modifier.fillMaxWidth())
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Clipboard Screen

@Composable
private fun ClipboardScreen(onBack: () -> Unit) {
    val context = LocalContext.current
    val svc = LinkForegroundService.activeService
    val items by (svc?.clipboard?.history ?: MutableStateFlow(emptyList())).collectAsState()

    Column(modifier = Modifier.fillMaxSize()) {
        ScreenTopBar(
            title = "Clipboard",
            onBack = onBack,
            trailing = {
                TextButton(onClick = {
                    val ok = svc?.clipboard?.sendCurrentClipboardNow() == true
                    Toast.makeText(context, if (ok) "Sent clipboard to Mac" else "Clipboard is empty", Toast.LENGTH_SHORT).show()
                }) { Text("Send now") }
            }
        )
        if (items.isEmpty()) {
            EmptyPlaceholder(
                icon = Icons.Default.ContentPaste,
                title = "No clipboard items yet",
                subtitle = "Items copied on your Mac or phone will appear here."
            )
        } else {
            LazyColumn(
                modifier = Modifier.fillMaxSize().padding(horizontal = 16.dp),
                verticalArrangement = Arrangement.spacedBy(2.dp)
            ) {
                itemsIndexed(items, key = { _, e -> e.id }) { idx, entry ->
                    val shape = groupRowShape(idx, items.size)
                    val isNewest = idx == 0
                    Surface(
                        color = if (isNewest) MaterialTheme.colorScheme.primaryContainer else MaterialTheme.colorScheme.surfaceContainer,
                        shape = shape,
                        modifier = Modifier.fillMaxWidth().clip(shape).clickable {
                            svc?.clipboard?.copyToLocal(entry.text)
                            Toast.makeText(context, "Copied to clipboard", Toast.LENGTH_SHORT).show()
                        }
                    ) {
                        Row(
                            modifier = Modifier.padding(14.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(12.dp)
                        ) {
                            IconCircleBadge(
                                icon = Icons.Default.ContentPaste,
                                tone = if (entry.fromMac) BadgeTone.PRIMARY else BadgeTone.SECONDARY
                            )
                            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                Text(
                                    entry.text,
                                    maxLines = 3,
                                    overflow = TextOverflow.Ellipsis,
                                    style = MaterialTheme.typography.bodyMedium,
                                    color = if (isNewest) MaterialTheme.colorScheme.onPrimaryContainer else MaterialTheme.colorScheme.onSurface
                                )
                                Text(
                                    if (entry.fromMac) "From Mac · Tap to copy" else "From Phone · Tap to copy",
                                    style = MaterialTheme.typography.labelSmall,
                                    color = if (isNewest) MaterialTheme.colorScheme.onPrimaryContainer.copy(alpha = 0.78f) else MaterialTheme.colorScheme.onSurfaceVariant
                                )
                            }
                            Icon(Icons.Default.ContentCopy, contentDescription = "Copy", modifier = Modifier.size(18.dp))
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Sectioned Settings Screen

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun SettingsMainScreen(
    settings: MirrorSettings,
    onUpdateSettings: (MirrorSettings) -> Unit,
    onNavigate: (AppRoute) -> Unit,
    onUnpair: () -> Unit,
    onBack: () -> Unit
) {
    val context = LocalContext.current
    val svc = LinkForegroundService.activeService
    val agentRunning by (svc?.agentSupervisor?.agentRunning ?: MutableStateFlow(false)).collectAsState()
    val agentStatus by (svc?.agentSupervisor?.statusText ?: MutableStateFlow("Off")).collectAsState()
    var showUnpairSheet by remember { mutableStateOf(false) }

    val smsPermGranted = ContextCompat.checkSelfPermission(context, Manifest.permission.READ_SMS) == PackageManager.PERMISSION_GRANTED
    val sendSmsGranted = ContextCompat.checkSelfPermission(context, Manifest.permission.SEND_SMS) == PackageManager.PERMISSION_GRANTED
    val photoPerm = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) Manifest.permission.READ_MEDIA_IMAGES else Manifest.permission.READ_EXTERNAL_STORAGE
    val photoPermGranted = ContextCompat.checkSelfPermission(context, photoPerm) == PackageManager.PERMISSION_GRANTED
    val pm = context.getSystemService(Context.POWER_SERVICE) as? PowerManager
    val ignoringBattery = pm?.isIgnoringBatteryOptimizations(context.packageName) == true
    var notifAccessGranted by remember { mutableStateOf(NotificationMirrorService.isAccessGranted(context)) }
    val lifecycleOwner = LocalLifecycleOwner.current
    DisposableEffect(lifecycleOwner) {
        val obs = LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_RESUME) {
                notifAccessGranted = NotificationMirrorService.isAccessGranted(context)
                if (notifAccessGranted && settings.notificationsEnabled) {
                    NotificationMirrorService.ensureRebound(context)
                }
            }
        }
        lifecycleOwner.lifecycle.addObserver(obs)
        onDispose { lifecycleOwner.lifecycle.removeObserver(obs) }
    }

    val permLauncher = rememberLauncherForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) {}

    Column(modifier = Modifier.fillMaxSize()) {
        ScreenTopBar(title = "", onBack = onBack)
        Column(
            modifier = Modifier
                .fillMaxSize()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 16.dp)
                .padding(bottom = 32.dp),
            verticalArrangement = Arrangement.spacedBy(22.dp)
        ) {
            Text(
                "Settings",
                style = MaterialTheme.typography.headlineLarge,
                fontWeight = FontWeight.SemiBold,
                modifier = Modifier.padding(start = 8.dp)
            )

            // 1. Mirroring
            SettingsSectionBlock("Mirroring") {
                GroupedActionRow(
                    index = 0, count = 5,
                    icon = Icons.Default.Notifications,
                    label = "Notifications",
                    hint = when {
                        !settings.notificationsEnabled -> "Off"
                        !notifAccessGranted -> "Notification access required — tap to set up"
                        NotificationMirrorService.isBound -> "On · Mirroring to your Mac"
                        else -> "On · Rebinding listener…"
                    },
                    tone = BadgeTone.PRIMARY,
                    supportingDot = when {
                        !settings.notificationsEnabled -> MaterialTheme.colorScheme.outline
                        !notifAccessGranted -> StatusPalette.Error
                        NotificationMirrorService.isBound -> StatusPalette.Online
                        else -> StatusPalette.Warn
                    },
                    onClick = { onNavigate(AppRoute.NOTIFICATIONS) }
                )
                GroupedSwitchRow(
                    index = 1, count = 5,
                    icon = Icons.Default.Sms,
                    label = "Mirror messages",
                    hint = "Show SMS threads on your Mac and reply",
                    checked = settings.smsEnabled,
                    onCheckedChange = {
                        onUpdateSettings(settings.copy(smsEnabled = it))
                        if (it) permLauncher.launch(arrayOf(Manifest.permission.READ_SMS, Manifest.permission.SEND_SMS, Manifest.permission.READ_CONTACTS))
                    },
                    notice = if (settings.smsEnabled && (!smsPermGranted || !sendSmsGranted)) {
                        {
                            InlinePermissionNotice(
                                title = "Grant SMS access",
                                message = "Allow LinkMyDroid to read and send SMS messages so conversations appear on your Mac.",
                                actionLabel = "Grant access"
                            ) {
                                permLauncher.launch(arrayOf(Manifest.permission.READ_SMS, Manifest.permission.SEND_SMS, Manifest.permission.READ_CONTACTS))
                            }
                        }
                    } else null
                )
                GroupedSwitchRow(
                    index = 2, count = 5,
                    icon = Icons.Default.MusicNote,
                    label = "Mirror media",
                    hint = "Show what's playing on your Mac with remote controls",
                    checked = settings.mediaEnabled,
                    onCheckedChange = { onUpdateSettings(settings.copy(mediaEnabled = it)) }
                )
                GroupedSwitchRow(
                    index = 3, count = 5,
                    icon = Icons.Default.PhotoLibrary,
                    label = "Mirror photos",
                    hint = "Browse recent 200 photos on your Mac on demand",
                    checked = settings.photosEnabled,
                    onCheckedChange = {
                        onUpdateSettings(settings.copy(photosEnabled = it))
                        if (it && !photoPermGranted) permLauncher.launch(arrayOf(photoPerm))
                    },
                    notice = if (settings.photosEnabled && !photoPermGranted) {
                        {
                            InlinePermissionNotice(
                                title = "Allow photo access",
                                message = "Allow LinkMyDroid to read your photos so your Mac can browse thumbnails.",
                                actionLabel = "Grant access"
                            ) { permLauncher.launch(arrayOf(photoPerm)) }
                        }
                    } else null
                )
                GroupedActionRow(
                    index = 4, count = 5,
                    icon = Icons.Default.ContentPasteGo,
                    label = "Automatic capture",
                    hint = if (settings.autoClipboardAgentEnabled) agentStatus else "Off. Set up Wireless debugging to auto-send copies.",
                    tone = BadgeTone.PRIMARY,
                    supportingDot = when {
                        agentRunning -> StatusPalette.Online
                        settings.autoClipboardAgentEnabled -> StatusPalette.Warn
                        else -> MaterialTheme.colorScheme.outline
                    },
                    onClick = { onNavigate(AppRoute.ADB_SETUP) }
                )
            }

            // 2. Mac
            SettingsSectionBlock("Mac") {
                GroupedSwitchRow(
                    index = 0, count = 1,
                    icon = Icons.Default.LockClock,
                    label = "Auto-lock",
                    hint = "Advertise Bluetooth beacon to lock your Mac when you walk away",
                    checked = settings.bleBeaconEnabled,
                    tone = BadgeTone.TERTIARY,
                    onCheckedChange = {
                        onUpdateSettings(settings.copy(bleBeaconEnabled = it))
                        if (it && Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                            permLauncher.launch(arrayOf(Manifest.permission.BLUETOOTH_ADVERTISE, Manifest.permission.BLUETOOTH_CONNECT))
                        }
                    }
                )
            }

            // 3. Connection
            SettingsSectionBlock("Connection") {
                GroupedActionRow(
                    index = 0, count = 2,
                    icon = Icons.Default.Dns,
                    label = "Relay server",
                    hint = if (settings.customRelayUrl.isNotBlank()) settings.customRelayUrl else "LAN-direct only",
                    onClick = { onNavigate(AppRoute.RELAY) }
                )
                GroupedActionRow(
                    index = 1, count = 2,
                    icon = Icons.Default.QrCodeScanner,
                    label = "Re-pair (Scan QR)",
                    hint = "Link with a different Mac or rotate key",
                    onClick = { onNavigate(AppRoute.QR_SCAN) }
                )
            }

            // 4. System & Support
            SettingsSectionBlock("System") {
                val modeLabel = settings.themeMode.replaceFirstChar { it.uppercase() }
                val accentLabel = AccentOption.fromKey(settings.accentColor).label
                GroupedActionRow(
                    index = 0, count = 4,
                    icon = Icons.Default.Palette,
                    label = "Appearance",
                    hint = "$modeLabel · $accentLabel",
                    onClick = { onNavigate(AppRoute.APPEARANCE) }
                )
                GroupedActionRow(
                    index = 1, count = 4,
                    icon = Icons.Default.BatteryStd,
                    label = "Battery optimization",
                    hint = if (ignoringBattery) "Disabled (background link stays alive)" else "Tap to disable for reliable background sync",
                    chevron = !ignoringBattery,
                    onClick = {
                        if (!ignoringBattery) {
                            runCatching {
                                context.startActivity(Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, Uri.parse("package:${context.packageName}")))
                            }
                        }
                    }
                )
                GroupedActionRow(
                    index = 2, count = 4,
                    icon = Icons.AutoMirrored.Filled.Article,
                    label = "Logs",
                    hint = "Connection & transport diagnostics",
                    onClick = { onNavigate(AppRoute.LOGS) }
                )
                GroupedActionRow(
                    index = 3, count = 4,
                    icon = Icons.Default.Info,
                    label = "About",
                    hint = "Version ${BuildConfig.VERSION_NAME} · Signing certificate",
                    onClick = { onNavigate(AppRoute.ABOUT) }
                )
            }

            // Separate bottom destructive card
            GroupedActionRow(
                index = 0, count = 1,
                icon = Icons.Default.LinkOff,
                label = "Remove pairing",
                hint = "Disconnect this Mac and delete the pairing key",
                destructive = true,
                chevron = false,
                onClick = { showUnpairSheet = true }
            )
        }
    }

    if (showUnpairSheet) {
        ModalBottomSheet(onDismissRequest = { showUnpairSheet = false }) {
            Column(
                modifier = Modifier.fillMaxWidth().padding(horizontal = 24.dp).padding(bottom = 32.dp),
                verticalArrangement = Arrangement.spacedBy(12.dp)
            ) {
                Text("Remove pairing?", style = MaterialTheme.typography.headlineSmall, fontWeight = FontWeight.SemiBold)
                Text(
                    "Your Mac will be disconnected and the pairing key deleted from this phone. Scan the QR code on your Mac to pair again.",
                    style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant
                )
                Spacer(Modifier.height(6.dp))
                Button(
                    onClick = {
                        showUnpairSheet = false
                        onUnpair()
                    },
                    colors = ButtonDefaults.buttonColors(
                        containerColor = MaterialTheme.colorScheme.error,
                        contentColor = MaterialTheme.colorScheme.onError
                    ),
                    shape = RoundedCornerShape(24.dp),
                    modifier = Modifier.fillMaxWidth().height(48.dp)
                ) { Text("Remove") }
                OutlinedButton(
                    onClick = { showUnpairSheet = false },
                    shape = RoundedCornerShape(24.dp),
                    modifier = Modifier.fillMaxWidth().height(48.dp)
                ) { Text("Cancel") }
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun PairLinkSheet(
    incoming: PairingConfig,
    currentMacName: String?,
    onPair: () -> Unit,
    onCancel: () -> Unit
) {
    ModalBottomSheet(onDismissRequest = onCancel) {
        Column(
            modifier = Modifier.fillMaxWidth().padding(horizontal = 24.dp).padding(bottom = 32.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            Text("Pair with this computer?", style = MaterialTheme.typography.headlineSmall, fontWeight = FontWeight.SemiBold)
            Text(
                "A link wants to connect this phone to another computer. It will get your clipboard, notifications, photos and anything else you share. Only continue if the link came from your own Mac.",
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant
            )
            InfoPair("Name given by the link", incoming.macName.replace(Regex("\\s+"), " ").take(60))
            InfoPair("Address", incoming.lanHost?.take(60) ?: "Not given")
            incoming.relayUrl?.let { InfoPair("Relay", it.take(120)) }
            currentMacName?.let { InfoPair("Replaces your pairing with", it) }
            Spacer(Modifier.height(6.dp))
            Button(
                onClick = onCancel,
                shape = RoundedCornerShape(24.dp),
                modifier = Modifier.fillMaxWidth().height(48.dp)
            ) { Text("Cancel") }
            OutlinedButton(
                onClick = onPair,
                shape = RoundedCornerShape(24.dp),
                modifier = Modifier.fillMaxWidth().height(48.dp)
            ) { Text("Pair") }
        }
    }
}

// MARK: - Sub-Screens (Appearance, Notifications, Automatic Capture, Relay, Logs, About, QR Scan)

@Composable
private fun AppearanceScreen(
    settings: MirrorSettings,
    onUpdateSettings: (MirrorSettings) -> Unit,
    onBack: () -> Unit
) {
    Column(modifier = Modifier.fillMaxSize()) {
        ScreenTopBar(title = "Appearance", onBack = onBack)
        Column(modifier = Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(20.dp)) {
            SettingsSectionBlock("Theme") {
                Surface(color = MaterialTheme.colorScheme.surfaceContainer, shape = RoundedCornerShape(20.dp), modifier = Modifier.fillMaxWidth()) {
                    Row(modifier = Modifier.padding(12.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        listOf("system" to "System", "light" to "Light", "dark" to "Dark").forEach { (key, label) ->
                            FilterChip(
                                selected = settings.themeMode == key,
                                onClick = { onUpdateSettings(settings.copy(themeMode = key)) },
                                label = { Text(label) },
                                modifier = Modifier.weight(1f)
                            )
                        }
                    }
                }
            }

            SettingsSectionBlock("Accent Color") {
                Surface(color = MaterialTheme.colorScheme.surfaceContainer, shape = RoundedCornerShape(20.dp), modifier = Modifier.fillMaxWidth()) {
                    Column(modifier = Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        AccentOption.entries.chunked(3).forEach { row ->
                            Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                row.forEach { opt ->
                                    FilterChip(
                                        selected = settings.accentColor == opt.key,
                                        onClick = { onUpdateSettings(settings.copy(accentColor = opt.key)) },
                                        label = { Text(opt.label) },
                                        modifier = Modifier.weight(1f)
                                    )
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun NotificationsSettingsScreen(
    settings: MirrorSettings,
    onUpdateSettings: (MirrorSettings) -> Unit,
    onBack: () -> Unit
) {
    val context = LocalContext.current
    var accessGranted by remember { mutableStateOf(NotificationMirrorService.isAccessGranted(context)) }
    var listenerBound by remember { mutableStateOf(NotificationMirrorService.isBound) }
    val lifecycleOwner = LocalLifecycleOwner.current

    DisposableEffect(lifecycleOwner) {
        val obs = LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_RESUME) {
                accessGranted = NotificationMirrorService.isAccessGranted(context)
                if (accessGranted) NotificationMirrorService.ensureRebound(context)
                listenerBound = NotificationMirrorService.isBound
            }
        }
        lifecycleOwner.lifecycle.addObserver(obs)
        onDispose { lifecycleOwner.lifecycle.removeObserver(obs) }
    }

    Column(modifier = Modifier.fillMaxSize()) {
        ScreenTopBar(title = "Notifications", onBack = onBack)
        Column(
            modifier = Modifier
                .fillMaxSize()
                .verticalScroll(rememberScrollState())
                .padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            GroupedSwitchRow(
                index = 0, count = 3,
                icon = Icons.Default.Notifications,
                label = "Mirror notifications",
                hint = when {
                    !settings.notificationsEnabled -> "Off"
                    !accessGranted -> "Waiting for Android Notification access"
                    listenerBound -> "Active · Forwarding phone notifications to your Mac"
                    else -> "Access granted · Binding service…"
                },
                checked = settings.notificationsEnabled,
                onCheckedChange = { enabled ->
                    onUpdateSettings(settings.copy(notificationsEnabled = enabled))
                    if (enabled && accessGranted) {
                        NotificationMirrorService.ensureRebound(context)
                        NotificationMirrorService.current()?.syncActiveNotifications()
                    }
                },
                notice = if (settings.notificationsEnabled && !accessGranted) {
                    {
                        InlinePermissionNotice(
                            title = "Allow Notification access",
                            message = "Enable \"LinkMyDroid Mirroring\" in Android Notification access. If the toggle is greyed out (Android 13+ sideloaded APK), tap App Info first → ⋮ (top right) → Allow restricted settings.",
                            actionLabel = "Open Notification Access"
                        ) {
                            context.startActivity(Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS))
                        }
                    }
                } else null
            )
            GroupedActionRow(
                index = 1, count = 3,
                icon = Icons.Default.Settings,
                label = "Open Notification Access",
                hint = if (accessGranted) "Granted (LinkMyDroid Mirroring)" else "Turn on LinkMyDroid Mirroring here",
                supportingDot = if (accessGranted) StatusPalette.Online else StatusPalette.Error,
                onClick = { context.startActivity(Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS)) }
            )
            GroupedActionRow(
                index = 2, count = 3,
                icon = Icons.Default.Info,
                label = "Open App Info (Restricted Settings)",
                hint = "If Notification access is greyed out: tap ⋮ → Allow restricted settings",
                onClick = {
                    val intent = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:${context.packageName}"))
                    context.startActivity(intent)
                }
            )

            Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                FilledTonalButton(
                    onClick = {
                        LinkForegroundService.activeService?.sendTestNotificationToMac()
                        Toast.makeText(context, "Sent test notification to Mac", Toast.LENGTH_SHORT).show()
                    },
                    modifier = Modifier.weight(1f)
                ) { Text("Send Test to Mac") }

                OutlinedButton(
                    onClick = {
                        NotificationMirrorService.ensureRebound(context)
                        NotificationMirrorService.current()?.syncActiveNotifications()
                        listenerBound = NotificationMirrorService.isBound
                        Toast.makeText(context, if (listenerBound) "Synced active notifications" else "Listener not bound yet", Toast.LENGTH_SHORT).show()
                    },
                    modifier = Modifier.weight(1f)
                ) { Text("Sync Now") }
            }
        }
    }
}

@Composable
private fun AutomaticCaptureScreen(
    settings: MirrorSettings,
    onUpdateSettings: (MirrorSettings) -> Unit,
    onBack: () -> Unit
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val svc = LinkForegroundService.activeService
    val adbEp by (svc?.adbClient?.connectEndpoint ?: MutableStateFlow(null)).collectAsState()
    val agentStatus by (svc?.agentSupervisor?.statusText ?: MutableStateFlow("Inactive")).collectAsState()
    var manualPort by remember { mutableStateOf("") }

    Column(modifier = Modifier.fillMaxSize()) {
        ScreenTopBar(title = "Automatic capture", onBack = onBack)
        Column(
            modifier = Modifier.verticalScroll(rememberScrollState()).padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp)
        ) {
            GroupedSwitchRow(
                index = 0, count = 1,
                icon = Icons.Default.ContentPasteGo,
                label = "Background clipboard agent",
                hint = "Status: $agentStatus",
                checked = settings.autoClipboardAgentEnabled,
                onCheckedChange = { onUpdateSettings(settings.copy(autoClipboardAgentEnabled = it)) }
            )
            Surface(color = MaterialTheme.colorScheme.surfaceContainer, shape = RoundedCornerShape(20.dp), modifier = Modifier.fillMaxWidth()) {
                Column(modifier = Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Text("Wireless debugging setup", style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
                    Text(
                        "Enable Wireless debugging in Developer options so LinkMyDroid can monitor background copies and automatically recover if Android stops the agent.",
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant
                    )
                    adbEp?.let {
                        Text("Detected local ADB: ${it.host}:${it.port}", fontFamily = FontFamily.Monospace, style = MaterialTheme.typography.bodySmall)
                    }
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                        OutlinedTextField(
                            value = manualPort,
                            onValueChange = { manualPort = it },
                            label = { Text("ADB Port") },
                            modifier = Modifier.weight(1f),
                            singleLine = true
                        )
                        Button(onClick = {
                            val p = manualPort.toIntOrNull() ?: adbEp?.port
                            if (p != null) {
                                scope.launch {
                                    val res = svc?.agentSupervisor?.triggerLaunchNow("127.0.0.1", p)
                                    Toast.makeText(context, if (res?.isSuccess == true) "Agent started" else "Failed to launch", Toast.LENGTH_SHORT).show()
                                }
                            }
                        }) { Text("Start") }
                    }
                    OutlinedButton(
                        onClick = { runCatching { context.startActivity(Intent(Settings.ACTION_APPLICATION_DEVELOPMENT_SETTINGS)) } },
                        modifier = Modifier.fillMaxWidth()
                    ) { Text("Open Developer Settings") }
                }
            }
        }
    }
}

@Composable
private fun RelayConfigScreen(
    settings: MirrorSettings,
    onUpdateSettings: (MirrorSettings) -> Unit,
    onBack: () -> Unit
) {
    val context = LocalContext.current
    var url by remember { mutableStateOf(settings.customRelayUrl) }
    var token by remember { mutableStateOf(settings.customRelayToken) }

    Column(modifier = Modifier.fillMaxSize()) {
        ScreenTopBar(title = "Relay server", onBack = onBack)
        Column(modifier = Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Text(
                "On the same Wi-Fi, LinkMyDroid connects directly to your Mac. Set your self-hosted relay URL here to stay linked away from home.",
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant
            )
            OutlinedTextField(value = url, onValueChange = { url = it }, label = { Text("Relay WebSocket URL (wss://…/ws)") }, modifier = Modifier.fillMaxWidth(), singleLine = true)
            OutlinedTextField(value = token, onValueChange = { token = it }, label = { Text("Relay Bearer Token (optional)") }, modifier = Modifier.fillMaxWidth(), singleLine = true)
            Button(
                onClick = {
                    onUpdateSettings(settings.copy(customRelayUrl = url.trim(), customRelayToken = token.trim()))
                    Toast.makeText(context, "Relay settings saved", Toast.LENGTH_SHORT).show()
                    onBack()
                },
                shape = RoundedCornerShape(24.dp),
                modifier = Modifier.fillMaxWidth().height(48.dp)
            ) { Text("Save") }
        }
    }
}

@Composable
private fun LogsScreen(onBack: () -> Unit) {
    val svc = LinkForegroundService.activeService
    val logs by (svc?.logs ?: MutableStateFlow(emptyList())).collectAsState()
    Column(modifier = Modifier.fillMaxSize()) {
        ScreenTopBar(title = "Logs", onBack = onBack)
        LazyColumn(modifier = Modifier.fillMaxSize().padding(horizontal = 16.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            itemsIndexed(logs) { _, line ->
                Text(line, fontFamily = FontFamily.Monospace, style = MaterialTheme.typography.bodySmall)
            }
        }
    }
}

@Composable
private fun AboutScreen(onBack: () -> Unit) {
    val context = LocalContext.current
    val certSha = remember { signingCertSha256(context) }

    Column(modifier = Modifier.fillMaxSize()) {
        ScreenTopBar(title = "About", onBack = onBack)
        Column(
            modifier = Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(24.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            Surface(
                color = androidx.compose.ui.graphics.Color.White,
                shape = RoundedCornerShape(24.dp),
                shadowElevation = 2.dp,
                modifier = Modifier.size(88.dp)
            ) {
                Image(
                    painter = painterResource(R.drawable.ic_launcher_foreground),
                    contentDescription = "LinkMyDroid",
                    modifier = Modifier.fillMaxSize().padding(4.dp)
                )
            }
            Text("LinkMyDroid", style = MaterialTheme.typography.headlineMedium, fontWeight = FontWeight.SemiBold)
            Text("Phone ↔ Mac clipboard, files & control", style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
            Spacer(Modifier.height(8.dp))
            Surface(color = MaterialTheme.colorScheme.surfaceContainer, shape = RoundedCornerShape(20.dp), modifier = Modifier.fillMaxWidth()) {
                Column(modifier = Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    InfoPair("Package", BuildConfig.APPLICATION_ID)
                    InfoPair("Version", "${BuildConfig.VERSION_NAME} (${BuildConfig.VERSION_CODE})")
                    InfoPair("Protocol", "LMD1 (HKDF-SHA256 + ChaCha20-Poly1305)")
                    InfoPair("License", "MIT License — Copyright (c) 2026 Kenny")
                    InfoPair("Signing SHA-256", certSha)
                }
            }
        }
    }
}

@Composable
private fun InfoPair(label: String, value: String) {
    Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
        Text(label, style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
        Text(value, style = MaterialTheme.typography.bodySmall, fontFamily = FontFamily.Monospace)
    }
}

@Composable
private fun QrScanScreen(onPaired: (PairingConfig) -> Unit, onBack: () -> Unit) {
    val context = LocalContext.current
    var hasCamera by remember {
        mutableStateOf(ContextCompat.checkSelfPermission(context, Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED)
    }
    var err by remember { mutableStateOf<String?>(null) }
    val camLauncher = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { hasCamera = it }
    LaunchedEffect(Unit) { if (!hasCamera) camLauncher.launch(Manifest.permission.CAMERA) }

    Column(modifier = Modifier.fillMaxSize()) {
        ScreenTopBar(title = "Scan QR Code", onBack = onBack)
        Column(modifier = Modifier.fillMaxSize().padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            if (hasCamera) {
                Surface(shape = RoundedCornerShape(24.dp), modifier = Modifier.fillMaxWidth().weight(1f)) {
                    QrScannerView(modifier = Modifier.fillMaxSize()) { scanned ->
                        val parsed = PairingConfig.parseQrUri(scanned)
                        if (parsed != null) onPaired(parsed) else err = "Not a LinkMyDroid pairing QR code"
                    }
                }
            } else {
                Box(Modifier.weight(1f).fillMaxWidth(), contentAlignment = Alignment.Center) {
                    Button(onClick = { camLauncher.launch(Manifest.permission.CAMERA) }) { Text("Grant Camera Permission") }
                }
            }
            Text("Point your camera at the Pairing QR shown in LinkMyDroid on your Mac.", style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
            err?.let { Text(it, color = MaterialTheme.colorScheme.error) }
        }
    }
}

private fun signingCertSha256(context: Context): String {
    return try {
        val pkgInfo = context.packageManager.getPackageInfo(
            context.packageName,
            PackageManager.GET_SIGNING_CERTIFICATES
        )
        val sig = pkgInfo.signingInfo?.apkContentsSigners?.firstOrNull() ?: return "unknown"
        sig.toByteArray().sha256Hex().chunked(2).joinToString(":").uppercase()
    } catch (_: Throwable) {
        "unavailable"
    }
}
