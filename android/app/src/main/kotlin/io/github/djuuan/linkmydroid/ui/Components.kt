package io.github.djuuan.linkmydroid.ui

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.animateContentSize
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.LaptopMac
import androidx.compose.material.icons.filled.WarningAmber
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

/** Connected Material 3 expressive corner radii: 20dp on outer edges, 4dp where rows touch. */
fun groupRowShape(index: Int, count: Int): RoundedCornerShape {
    val top = if (index == 0) 20.dp else 4.dp
    val bottom = if (index == count - 1) 20.dp else 4.dp
    return RoundedCornerShape(topStart = top, topEnd = top, bottomStart = bottom, bottomEnd = bottom)
}

fun segmentedTileShape(first: Boolean, last: Boolean): RoundedCornerShape {
    val start = if (first) 18.dp else 6.dp
    val end = if (last) 18.dp else 6.dp
    return RoundedCornerShape(topStart = start, bottomStart = start, topEnd = end, bottomEnd = end)
}

enum class BadgeTone { PRIMARY, SECONDARY, TERTIARY, ERROR }

@Composable
fun IconCircleBadge(
    icon: ImageVector,
    tone: BadgeTone = BadgeTone.SECONDARY,
    sizeDp: Int = 40
) {
    val cs = MaterialTheme.colorScheme
    val (bg, tint) = when (tone) {
        BadgeTone.PRIMARY -> cs.primaryContainer to cs.onPrimaryContainer
        BadgeTone.SECONDARY -> cs.secondaryContainer to cs.onSecondaryContainer
        BadgeTone.TERTIARY -> cs.tertiaryContainer to cs.onTertiaryContainer
        BadgeTone.ERROR -> cs.errorContainer to cs.onErrorContainer
    }
    Box(
        modifier = Modifier.size(sizeDp.dp).clip(CircleShape).background(bg),
        contentAlignment = Alignment.Center
    ) {
        Icon(icon, contentDescription = null, tint = tint, modifier = Modifier.size((sizeDp * 0.52f).dp))
    }
}

data class StatTileModel(
    val icon: ImageVector,
    val value: String,
    val label: String,
    val accent: Boolean = false
)

/**
 * Hero StatusCard matching the expressive Material 3 Home card:
 * - 32dp rounded container (`primaryContainer` when linked, `surfaceContainer` when offline)
 * - 76dp squircle laptop badge + top-right status pill with colored dot
 * - Bold Mac name + "Paired Mac" subtitle
 * - Animated segmented bottom stat tiles (Transport, Battery, Proximity)
 */
@Composable
fun HeroStatusCard(
    macName: String,
    connected: Boolean,
    statusLabel: String,
    statusDotColor: Color,
    stats: List<StatTileModel>
) {
    val cs = MaterialTheme.colorScheme
    val container by animateColorAsState(if (connected) cs.primaryContainer else cs.surfaceContainer, label = "cardBg")
    val ink = if (connected) cs.onPrimaryContainer else cs.onSurface
    val subInk = if (connected) cs.onPrimaryContainer.copy(alpha = 0.78f) else cs.onSurfaceVariant
    val markBg by animateColorAsState(if (connected) cs.primary else cs.surfaceContainerHighest, label = "markBg")
    val markTint = if (connected) cs.onPrimary else cs.onSurfaceVariant

    Surface(
        color = container,
        shape = RoundedCornerShape(32.dp),
        modifier = Modifier.fillMaxWidth()
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(20.dp)
                .animateContentSize()
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.Top
            ) {
                Surface(
                    color = markBg,
                    shape = RoundedCornerShape(26.dp),
                    modifier = Modifier.size(76.dp)
                ) {
                    Box(contentAlignment = Alignment.Center) {
                        Icon(Icons.Default.LaptopMac, contentDescription = null, tint = markTint, modifier = Modifier.size(40.dp))
                    }
                }
                Surface(
                    color = cs.background,
                    shape = RoundedCornerShape(16.dp)
                ) {
                    Row(
                        modifier = Modifier.height(32.dp).padding(horizontal = 13.dp),
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Box(modifier = Modifier.size(8.dp).clip(CircleShape).background(statusDotColor))
                        Text(statusLabel, style = MaterialTheme.typography.labelLarge, fontWeight = FontWeight.Medium, color = cs.onSurface)
                    }
                }
            }

            Spacer(Modifier.height(18.dp))

            Text(
                text = macName,
                fontSize = 27.sp,
                lineHeight = 32.sp,
                fontWeight = FontWeight.SemiBold,
                color = ink,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis
            )
            Text("Paired Mac", style = MaterialTheme.typography.bodyMedium, color = subInk)

            AnimatedVisibility(visible = connected && stats.isNotEmpty()) {
                Row(
                    modifier = Modifier.fillMaxWidth().padding(top = 18.dp),
                    horizontalArrangement = Arrangement.spacedBy(6.dp)
                ) {
                    stats.forEachIndexed { idx, stat ->
                        val tileBg = if (stat.accent) cs.tertiaryContainer else cs.onPrimaryContainer.copy(alpha = 0.08f)
                        val tileInk = if (stat.accent) cs.onTertiaryContainer else cs.onPrimaryContainer
                        val tileSub = if (stat.accent) cs.onTertiaryContainer.copy(alpha = 0.85f) else cs.onPrimaryContainer.copy(alpha = 0.78f)
                        Surface(
                            color = tileBg,
                            shape = segmentedTileShape(idx == 0, idx == stats.lastIndex),
                            modifier = Modifier.weight(1f)
                        ) {
                            Column(
                                modifier = Modifier.fillMaxWidth().padding(12.dp),
                                verticalArrangement = Arrangement.spacedBy(6.dp)
                            ) {
                                Icon(stat.icon, contentDescription = null, tint = tileInk, modifier = Modifier.size(20.dp))
                                Column {
                                    Text(stat.value, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold, color = tileInk, maxLines = 1)
                                    Text(stat.label, style = MaterialTheme.typography.labelMedium, color = tileSub, maxLines = 1)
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
fun RowScope.QuickActionTile(
    icon: ImageVector,
    label: String,
    enabled: Boolean = true,
    done: Boolean = false,
    badge: String? = null,
    filledPrimary: Boolean = false,
    onClick: (() -> Unit)? = null
) {
    val cs = MaterialTheme.colorScheme
    val bg = when {
        !enabled || onClick == null -> cs.surfaceContainer
        done -> cs.tertiaryContainer
        filledPrimary -> cs.secondaryContainer
        else -> cs.surfaceContainerHigh
    }
    val ink = when {
        !enabled || onClick == null -> cs.onSurfaceVariant.copy(alpha = 0.55f)
        done -> cs.onTertiaryContainer
        filledPrimary -> cs.onSecondaryContainer
        else -> cs.onSurface
    }

    Surface(
        color = bg,
        shape = RoundedCornerShape(22.dp),
        modifier = Modifier
            .weight(1f)
            .height(92.dp)
            .clip(RoundedCornerShape(22.dp))
            .then(if (enabled && onClick != null) Modifier.clickable(onClick = onClick) else Modifier)
    ) {
        Column(
            modifier = Modifier.fillMaxWidth().padding(14.dp),
            verticalArrangement = Arrangement.SpaceBetween
        ) {
            Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
                Icon(if (done) Icons.Default.Check else icon, contentDescription = null, tint = ink, modifier = Modifier.size(24.dp))
                if (badge != null) {
                    Surface(color = cs.surfaceContainerHighest, shape = RoundedCornerShape(8.dp)) {
                        Text(badge, style = MaterialTheme.typography.labelSmall, color = cs.onSurfaceVariant, modifier = Modifier.padding(horizontal = 7.dp, vertical = 2.dp))
                    }
                }
            }
            Text(label, style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.SemiBold, color = ink, maxLines = 1)
        }
    }
}

@Composable
fun SettingsSectionBlock(label: String, content: @Composable () -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Text(
            text = label,
            style = MaterialTheme.typography.labelLarge,
            fontWeight = FontWeight.SemiBold,
            color = MaterialTheme.colorScheme.primary,
            modifier = Modifier.padding(start = 12.dp)
        )
        Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
            content()
        }
    }
}

@Composable
fun GroupedActionRow(
    index: Int,
    count: Int,
    icon: ImageVector,
    label: String,
    hint: String? = null,
    tone: BadgeTone = BadgeTone.SECONDARY,
    supportingDot: Color? = null,
    chevron: Boolean = true,
    destructive: Boolean = false,
    onClick: () -> Unit
) {
    val cs = MaterialTheme.colorScheme
    val shape = groupRowShape(index, count)
    Surface(
        color = cs.surfaceContainer,
        shape = shape,
        modifier = Modifier.fillMaxWidth().clip(shape).clickable(onClick = onClick)
    ) {
        Row(
            modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 14.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            IconCircleBadge(icon = icon, tone = if (destructive) BadgeTone.ERROR else tone)
            Spacer(Modifier.width(14.dp))
            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(
                    text = label,
                    style = MaterialTheme.typography.titleMedium,
                    fontWeight = FontWeight.Medium,
                    color = if (destructive) cs.error else cs.onSurface
                )
                if (!hint.isNullOrEmpty()) {
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        if (supportingDot != null) {
                            Box(Modifier.size(7.dp).clip(CircleShape).background(supportingDot))
                        }
                        Text(
                            text = hint,
                            style = MaterialTheme.typography.bodySmall,
                            color = cs.onSurfaceVariant,
                            maxLines = 2,
                            overflow = TextOverflow.Ellipsis
                        )
                    }
                }
            }
            if (chevron) {
                Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, contentDescription = null, tint = cs.onSurfaceVariant)
            }
        }
    }
}

@Composable
fun GroupedSwitchRow(
    index: Int,
    count: Int,
    icon: ImageVector,
    label: String,
    hint: String,
    checked: Boolean,
    tone: BadgeTone = BadgeTone.PRIMARY,
    onCheckedChange: (Boolean) -> Unit,
    notice: (@Composable () -> Unit)? = null
) {
    val cs = MaterialTheme.colorScheme
    val shape = groupRowShape(index, count)
    Surface(color = cs.surfaceContainer, shape = shape, modifier = Modifier.fillMaxWidth()) {
        Column(modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 14.dp)) {
            Row(modifier = Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                IconCircleBadge(icon = icon, tone = tone)
                Spacer(Modifier.width(14.dp))
                Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    Text(label, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.Medium, color = cs.onSurface)
                    Text(hint, style = MaterialTheme.typography.bodySmall, color = cs.onSurfaceVariant)
                }
                Spacer(Modifier.width(8.dp))
                Switch(checked = checked, onCheckedChange = onCheckedChange)
            }
            if (notice != null) {
                Spacer(Modifier.height(10.dp))
                notice()
            }
        }
    }
}

@Composable
fun InlinePermissionNotice(title: String, message: String, actionLabel: String, onAction: () -> Unit) {
    val cs = MaterialTheme.colorScheme
    Surface(
        color = cs.surfaceContainerHigh,
        shape = RoundedCornerShape(14.dp),
        modifier = Modifier.fillMaxWidth()
    ) {
        Column(modifier = Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Icon(Icons.Default.WarningAmber, contentDescription = null, tint = cs.primary, modifier = Modifier.size(18.dp))
                Text(title, style = MaterialTheme.typography.labelLarge, fontWeight = FontWeight.SemiBold, color = cs.onSurface)
            }
            Text(message, style = MaterialTheme.typography.bodySmall, color = cs.onSurfaceVariant)
            FilledTonalButton(onClick = onAction) { Text(actionLabel) }
        }
    }
}

@Composable
fun ScreenTopBar(
    title: String,
    onBack: (() -> Unit)? = null,
    trailing: (@Composable () -> Unit)? = null
) {
    Row(
        modifier = Modifier.fillMaxWidth().height(56.dp).padding(horizontal = 8.dp),
        verticalAlignment = Alignment.CenterVertically
    ) {
        if (onBack != null) {
            IconButton(onClick = onBack) {
                Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "Back")
            }
        } else {
            Spacer(Modifier.width(12.dp))
        }
        Text(
            text = title,
            style = MaterialTheme.typography.titleLarge,
            fontWeight = FontWeight.SemiBold,
            color = MaterialTheme.colorScheme.onSurface,
            modifier = Modifier.weight(1f)
        )
        trailing?.invoke()
    }
}

@Composable
fun EmptyPlaceholder(icon: ImageVector, title: String, subtitle: String) {
    Column(
        modifier = Modifier.fillMaxWidth().padding(32.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(10.dp)
    ) {
        IconCircleBadge(icon = icon, tone = BadgeTone.SECONDARY, sizeDp = 72)
        Text(title, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold, color = MaterialTheme.colorScheme.onSurface)
        Text(subtitle, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}
