package io.github.djuuan.linkmydroid.ui.theme

import android.os.Build
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.ColorScheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.dynamicDarkColorScheme
import androidx.compose.material3.dynamicLightColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext

object StatusPalette {
    val Online = Color(0xFF2ECC71)
    val Warn = Color(0xFFF39C12)
    val Error = Color(0xFFE5484D)
}

enum class AccentOption(val key: String, val label: String, val darkPrimary: Color, val lightPrimary: Color, val darkContainer: Color, val lightContainer: Color) {
    DYNAMIC("dynamic", "System", Color(0xFF5B8DEF), Color(0xFF2B62C9), Color(0xFF1E355E), Color(0xFFD8E5FF)),
    BLUE("blue", "Blue", Color(0xFFA8C7FA), Color(0xFF2B62C9), Color(0xFF244171), Color(0xFFD8E5FF)),
    TEAL("teal", "Teal", Color(0xFF5EEAD4), Color(0xFF0F766E), Color(0xFF134E4A), Color(0xFFCCFBF1)),
    VIOLET("violet", "Violet", Color(0xFFC4B5FD), Color(0xFF6D28D9), Color(0xFF3B2170), Color(0xFFEDE9FE)),
    ROSE("rose", "Rose", Color(0xFFFDA4AF), Color(0xFFBE123C), Color(0xFF6B1A2E), Color(0xFFFFE4E6)),
    AMBER("amber", "Amber", Color(0xFFFCD34D), Color(0xFFB45309), Color(0xFF59380B), Color(0xFFFEF3C7));

    companion object {
        fun fromKey(key: String): AccentOption = entries.firstOrNull { it.key == key } ?: DYNAMIC
    }
}

private fun seededDark(opt: AccentOption): ColorScheme = darkColorScheme(
    primary = opt.darkPrimary,
    onPrimary = Color(0xFF0A192F),
    primaryContainer = opt.darkContainer,
    onPrimaryContainer = Color(0xFFE6EEFF),
    secondary = Color(0xFFBAC6DA),
    secondaryContainer = Color(0xFF2E3646),
    onSecondaryContainer = Color(0xFFDAE3F4),
    tertiary = Color(0xFF7DD3A8),
    tertiaryContainer = Color(0xFF1D4432),
    onTertiaryContainer = Color(0xFFC9F3DD),
    background = Color(0xFF101318),
    surface = Color(0xFF101318),
    surfaceContainer = Color(0xFF1B1F26),
    surfaceContainerHigh = Color(0xFF242933),
    surfaceContainerHighest = Color(0xFF2E3440)
)

private fun seededLight(opt: AccentOption): ColorScheme = lightColorScheme(
    primary = opt.lightPrimary,
    onPrimary = Color.White,
    primaryContainer = opt.lightContainer,
    onPrimaryContainer = Color(0xFF0E2244),
    secondary = Color(0xFF525F74),
    secondaryContainer = Color(0xFFE1E8F4),
    onSecondaryContainer = Color(0xFF162030),
    tertiary = Color(0xFF166534),
    tertiaryContainer = Color(0xFFD1FAE5),
    onTertiaryContainer = Color(0xFF064E3B),
    background = Color(0xFFF6F7FB),
    surface = Color(0xFFF6F7FB),
    surfaceContainer = Color(0xFFFFFFFF),
    surfaceContainerHigh = Color(0xFFEEF1F6),
    surfaceContainerHighest = Color(0xFFE3E7F0)
)

@Composable
fun LinkMyDroidTheme(
    themeMode: String = "system",
    accentKey: String = "dynamic",
    content: @Composable () -> Unit
) {
    val darkTheme = when (themeMode) {
        "dark" -> true
        "light" -> false
        else -> isSystemInDarkTheme()
    }
    val opt = AccentOption.fromKey(accentKey)
    val context = LocalContext.current
    val scheme = when {
        opt == AccentOption.DYNAMIC && Build.VERSION.SDK_INT >= Build.VERSION_CODES.S -> {
            if (darkTheme) dynamicDarkColorScheme(context) else dynamicLightColorScheme(context)
        }
        darkTheme -> seededDark(opt)
        else -> seededLight(opt)
    }
    MaterialTheme(colorScheme = scheme, content = content)
}
