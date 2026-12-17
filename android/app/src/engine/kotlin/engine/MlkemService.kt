/*
 * This file is part of Blokada.
 *
 * This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at https://mozilla.org/MPL/2.0/.
 *
 * Copyright © 2026 Blocka AB. All rights reserved.
 */

package engine

import org.bouncycastle.crypto.kems.MLKEMGenerator
import org.bouncycastle.crypto.params.MLKEMParameters
import org.bouncycastle.crypto.params.MLKEMPublicKeyParameters
import java.security.SecureRandom

/**
 * ML-KEM-768 encapsulation to a gateway's key, for the WireGuard preshared
 * key. Android has no platform ML-KEM, so this uses BouncyCastle's low-level
 * API; the shared secret goes to Dart, which derives the key the same way the
 * gateway does.
 */
object MlkemService {
    private val random = SecureRandom()

    /** Returns the shared secret and the 1088 byte ciphertext. */
    fun encapsulate(publicKey: ByteArray): Pair<ByteArray, ByteArray> {
        val key = MLKEMPublicKeyParameters(MLKEMParameters.ml_kem_768, publicKey)
        val result = MLKEMGenerator(random).generateEncapsulated(key)
        return result.secret to result.encapsulation
    }
}
