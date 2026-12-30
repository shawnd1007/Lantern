package com.nuvio.app.features.settings

import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.material3.Text

// A restored route can still reference the old account destination.
internal fun LazyListScope.accountSettingsContent(
    isTablet: Boolean,
) {
    item { Text("Your library and viewing history are stored on this device.") }
}
