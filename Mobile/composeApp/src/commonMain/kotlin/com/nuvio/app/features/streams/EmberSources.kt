package com.nuvio.app.features.streams

import com.nuvio.app.core.auth.AuthRepository
import com.nuvio.app.core.auth.AuthState
import com.nuvio.app.features.profiles.ProfileRepository
import com.nuvio.app.features.addons.AddonManifest
import com.nuvio.app.features.addons.AddonResource
import com.nuvio.app.features.addons.ManagedAddon
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlin.coroutines.resume

class EmberMediaLink(val label: String, val details: String, val address: String, val filename: String?)

interface EmberSourceProvider {
    fun openSetup()
    fun available(profile: String): List<String>
    fun uninstall(profile: String, source: String): Boolean
    fun resolve(profile: String, source: String, type: String, video: String,
                completion: (List<EmberMediaLink>, String?) -> Unit)
}

// Swift owns credentials. Only playable results enter the regular source picker.
object EmberSources {
    var provider: EmberSourceProvider? = null

    val profile: String get() {
        val user = (AuthRepository.state.value as? AuthState.Authenticated)?.userId ?: "local"
        return user + "-" + ProfileRepository.activeProfileId
    }

    private const val prefix = "emberdeck://quick-setup/"
    internal fun isManaged(url: String) = url.startsWith(prefix)

    // Persist only stable local identifiers. The native bridge owns the authenticated URLs.
    internal fun installed(): List<ManagedAddon> {
        val types = listOf("movie", "series")
        return provider?.available(profile).orEmpty().distinct().map { source ->
            val slug = source.lowercase().replace(" ", "-")
            val url = prefix + slug + "/manifest.json"
            ManagedAddon(manifestUrl = url, manifest = AddonManifest(
                id = "ember." + slug, name = source, version = "1.0",
                description = "Quick Setup · Movies and TV",
                resources = listOf(AddonResource("stream", types)), types = types,
                transportUrl = url,
            ))
        }
    }

    internal suspend fun streams(addon: InstalledStreamAddonTarget, type: String, video: String): List<StreamItem> {
        val bridge = provider ?: return emptyList()
        val scope = profile
        val links = suspendCancellableCoroutine<List<EmberMediaLink>> { pending ->
            bridge.resolve(scope, addon.manifest.name, type, video) { values, diagnostic ->
                if (pending.isActive) {
                    if (values.isEmpty() && diagnostic != null) {
                        pending.resumeWith(Result.failure(IllegalStateException(diagnostic)))
                    } else pending.resume(values)
                }
            }
        }
        if (scope != profile) return emptyList()
        return links.map { link ->
            StreamItem(name = link.label, description = link.details,
                       url = link.address, addonName = addon.addonName, addonId = addon.addonId,
                       behaviorHints = StreamBehaviorHints(filename = link.filename))
        }
    }
}
