/*
 * This file is part of Blokada.
 *
 * This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at https://mozilla.org/MPL/2.0/.
 *
 * Copyright © 2026 Blocka AB. All rights reserved.
 *
 * @author Karol Gusak (karol@blocka.net)
 */

package binding

import androidx.credentials.ClearCredentialStateRequest
import androidx.credentials.CreateRestoreCredentialRequest
import androidx.credentials.CredentialManager
import androidx.credentials.GetCredentialRequest
import androidx.credentials.GetRestoreCredentialOption
import androidx.credentials.RestoreCredential
import androidx.credentials.exceptions.NoCredentialException
import androidx.credentials.exceptions.restorecredential.E2eeUnavailableException
import channel.accountrestore.AccountRestoreOps
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import service.ContextService
import service.FlutterService
import utils.Logger
import utils.cause
import java.io.File
import java.security.SecureRandom

/**
 * Android Restore Credentials for the account ID, so a user moving to a new
 * phone opens the app on their old account even when Auto Backup is off or
 * did not run. The Dart side (AccountRestoreKey) decides when to write, read
 * and clear the key; this only talks to Credential Manager.
 *
 * Credential Manager needs Play services 24.22 or newer. Where it is missing
 * every call fails, and the Dart side treats that as no key.
 */
object AccountRestoreBinding : AccountRestoreOps {
    private val flutter by lazy { FlutterService }
    private val context by lazy { ContextService }
    private val manager by lazy { CredentialManager.create(context.requireAppContext()) }
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    private val random = SecureRandom()

    /**
     * The account ID this install last wrote a key for. In noBackupFilesDir,
     * because a copy restored by Auto Backup would make a new device skip
     * creating its own key.
     */
    private val marker by lazy {
        File(context.requireAppContext().noBackupFilesDir, "restore_key_account")
    }

    init {
        AccountRestoreOps.setUp(flutter.engine.dartExecutor.binaryMessenger, this)
    }

    override fun doGetRestoreKey(callback: (Result<String?>) -> Unit) {
        scope.launch {
            val result = try {
                val option = GetRestoreCredentialOption(RestoreKeyJson.getRequest(challenge()))
                val response = manager.getCredential(
                    context.requireContext(),
                    GetCredentialRequest(listOf(option))
                )
                val credential = response.credential
                val id = if (credential is RestoreCredential) {
                    RestoreKeyJson.accountIdFrom(credential.authenticationResponseJson)
                } else null
                Result.success(id)
            } catch (ex: NoCredentialException) {
                Result.success(null)
            } catch (ex: Exception) {
                Logger.w("RestoreKey", "Could not read restore key".cause(ex))
                Result.failure(ex)
            }
            callback(result)
        }
    }

    override fun doSetRestoreKey(accountId: String, callback: (Result<Unit>) -> Unit) {
        scope.launch {
            val result = try {
                // Launch writes on every start; one file read keeps that cheap.
                if (readMarker() != accountId) {
                    // The old key is about to go, so the marker must not keep
                    // naming it: if the create below fails, a later switch back
                    // to that account would otherwise skip writing its key.
                    deleteMarker()
                    // Replace, never stack: only the latest account may come back.
                    // Best effort, a failed clear must not stop the new key.
                    try {
                        clearKey()
                    } catch (ex: Exception) {
                        Logger.w("RestoreKey", "Could not clear old restore key".cause(ex))
                    }
                    // A local-only key is retried next launch, so it moves to
                    // the cloud once the user sets up a screen lock.
                    if (createKey(accountId)) writeMarker(accountId)
                }
                Result.success(Unit)
            } catch (ex: Exception) {
                Logger.w("RestoreKey", "Could not create restore key".cause(ex))
                Result.failure(ex)
            }
            callback(result)
        }
    }

    override fun doClearRestoreKey(callback: (Result<Unit>) -> Unit) {
        scope.launch {
            val result = try {
                deleteMarker()
                clearKey()
                Result.success(Unit)
            } catch (ex: Exception) {
                Logger.w("RestoreKey", "Could not clear restore key".cause(ex))
                Result.failure(ex)
            }
            callback(result)
        }
    }

    /**
     * End-to-end encrypted cloud backup first, so the key also restores from
     * the cloud and not only in a device-to-device transfer. A device without
     * E2EE (no screen lock) can still hand the key over device to device.
     * Returns whether the key is backed up to the cloud.
     */
    private suspend fun createKey(accountId: String): Boolean {
        val json = RestoreKeyJson.createRequest(accountId, challenge())
        try {
            manager.createCredential(
                context.requireContext(),
                CreateRestoreCredentialRequest(json, isCloudBackupEnabled = true)
            )
            return true
        } catch (ex: E2eeUnavailableException) {
            Logger.w("RestoreKey", "No E2EE backup, creating a local-only restore key")
            manager.createCredential(
                context.requireContext(),
                CreateRestoreCredentialRequest(json, isCloudBackupEnabled = false)
            )
            return false
        }
    }

    private suspend fun clearKey() {
        manager.clearCredentialState(
            ClearCredentialStateRequest(ClearCredentialStateRequest.TYPE_CLEAR_RESTORE_CREDENTIAL)
        )
    }

    /** Never verified (see RestoreKeyJson), but WebAuthn requires one. */
    private fun challenge(): ByteArray = ByteArray(32).also { random.nextBytes(it) }

    private suspend fun readMarker(): String? = withContext(Dispatchers.IO) {
        if (marker.exists()) marker.readText() else null
    }

    private suspend fun writeMarker(accountId: String) = withContext(Dispatchers.IO) {
        marker.writeText(accountId)
    }

    private suspend fun deleteMarker() = withContext(Dispatchers.IO) {
        marker.delete()
    }
}
