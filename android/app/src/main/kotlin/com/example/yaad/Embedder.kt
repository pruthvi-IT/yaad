package com.example.yaad

import com.google.ai.edge.litertlm.Backend
import com.google.ai.edge.litertlm.EmbeddingEngine
import com.google.ai.edge.litertlm.EmbeddingEngineConfig
import com.google.ai.edge.litertlm.InputData
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import java.io.File
import kotlin.math.sqrt

class Embedder(private val model: File, private val cacheDir: File) {
    private var engine: EmbeddingEngine? = null
    private val lock = Mutex()

    /** Vectors from different models can't be compared, so store this with each vector. */
    val modelId: String = "${model.name}:${model.length()}"

    private fun readyEngine(): EmbeddingEngine =
        engine ?: EmbeddingEngine(
            EmbeddingEngineConfig(
                modelPath = model.absolutePath,
                backend = Backend.CPU(),
                cacheDir = cacheDir.absolutePath,
            )
        ).also {
            it.initialize()
            engine = it
        }

    private suspend fun embed(input: String): FloatArray = withContext(Dispatchers.Default) {
        lock.withLock {
            normalize(readyEngine().computeEmbedding(listOf(InputData.Text(input))).embedding)
        }
    }

    suspend fun forSimilarity(text: String): FloatArray =
        embed("task: sentence similarity | query: ${text.trim()}")

    suspend fun forQuery(text: String): FloatArray =
        embed("task: search result | query: ${text.trim()}")

    suspend fun forDocument(title: String, text: String): FloatArray =
        embed("title: ${title.ifBlank { "none" }} | text: ${text.trim()}")

    suspend fun close() = lock.withLock {
        engine?.close()
        engine = null
    }

    companion object {
        private fun dot(a: FloatArray, b: FloatArray): Float {
            var sum = 0f
            for (i in a.indices) sum += a[i] * b[i]
            return sum
        }

        fun normalize(v: FloatArray): FloatArray {
            val length = sqrt(dot(v, v))
            return if (length == 0f) v else FloatArray(v.size) { v[it] / length }
        }
    }
}
