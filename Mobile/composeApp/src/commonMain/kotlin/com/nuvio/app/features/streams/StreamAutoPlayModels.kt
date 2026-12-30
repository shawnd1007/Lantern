package com.nuvio.app.features.streams

enum class StreamAutoPlayMode {
    MANUAL,
    BEST_QUALITY,
    FIRST_STREAM,
    REGEX_MATCH,
}

enum class StreamAutoPlaySource {
    ALL_SOURCES,
    INSTALLED_ADDONS_ONLY,
    ENABLED_PLUGINS_ONLY,
}
