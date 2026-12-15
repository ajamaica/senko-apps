package com.usesenko.app.provider

import com.usesenko.app.data.model.LLMError
import com.usesenko.app.data.model.LLMModel
import com.usesenko.app.data.model.LLMStreamChunk
import com.usesenko.app.provider.openai.OpenAIProvider
import org.junit.Assert.*
import org.junit.Test
import java.io.BufferedReader
import java.io.StringReader
import java.io.IOException
import java.lang.reflect.InvocationTargetException
import kotlin.coroutines.Continuation
import kotlin.coroutines.EmptyCoroutineContext

/** Verify the provider's private reader adapter without OAuth calls or stubbed Base64 success. */
class CodexImageStreamAdapterTest {
    private fun failure(reader: BufferedReader): Throwable {
        val provider = OpenAIProvider(apiKey = "test", model = LLMModel.gpt4oMini)
        val method = provider.javaClass.declaredMethods.single { it.name == "handleCodexImageStream" }
        method.isAccessible = true
        val emit: (LLMStreamChunk) -> Unit = { fail("Unexpected chunk: $it") }
        val continuation = object : Continuation<Unit> {
            override val context = EmptyCoroutineContext
            override fun resumeWith(result: Result<Unit>) { result.getOrThrow() }
        }
        return try {
            method.invoke(provider, reader, emit, continuation)
            error("Expected failure")
        } catch (e: InvocationTargetException) { e.targetException }
    }
    private fun failure(body: String) = failure(StringReader(body).buffered())

    @Test fun emptyReaderKeepsNoImageError() {
        assertEquals("No image data in Codex response", (failure("") as LLMError.ProviderError).detail)
    }
    @Test fun refusalPreservesTrimmedReason() {
        val body = """data:{"type":"response.output_text.delta","delta":"  declined  "}""" + "\n"
        assertEquals("Image generation was rejected by the safety system: declined", (failure(body) as LLMError.ProviderError).detail)
    }
    @Test fun nestedErrorWinsOverOuterMessage() {
        val body = """data: {"type":"response.failed","response":{"error":{"message":"nested"}},"error":{"message":"outer"}}""" + "\n"
        assertEquals("nested", (failure(body) as LLMError.ProviderError).detail)
    }
    @Test fun readerIoFailurePropagatesUnchanged() {
        val expected = IOException("read failure")
        val reader = object : BufferedReader(StringReader("")) { override fun readLine(): String = throw expected }
        assertSame(expected, failure(reader))
    }
}
