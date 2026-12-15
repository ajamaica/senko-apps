package com.usesenko.app.sandbox.offload

import com.usesenko.app.sandbox.NativeOffloadResult
import org.json.JSONObject

internal fun shizukuReply(args: OffloadArgs, data: Any? = null, code: String? = null, message: String? = null): NativeOffloadResult {
    val error = code?.let { JSONObject().put("code",it).put("message",message) }
    val envelope = JSONObject().put("ok",code==null).apply { data?.let{put("data",it)};error?.let{put("error",it)} }
    return NativeOffloadResult(if(code==null)0 else 1,OffloadOutput.formatBody(envelope.toString(2),args)+"\n")
}

/** Formatting bridge for the retained activity parser. */
internal open class ShizukuReplies {
    protected fun okEnvelope(payload:Any,args:OffloadArgs)=shizukuReply(args,payload)
    protected fun errEnvelope(code:String,message:String,args:OffloadArgs)=shizukuReply(args,code=code,message=message)
}
