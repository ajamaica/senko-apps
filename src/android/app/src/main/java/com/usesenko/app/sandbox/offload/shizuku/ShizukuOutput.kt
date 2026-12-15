package com.usesenko.app.sandbox.offload

import org.json.JSONArray
import org.json.JSONObject

/** Parsers consume system command text; they never perform privileged work. */
internal object ShizukuOutput {
    private fun obj(vararg values: Pair<String,Any?>)=JSONObject().apply{values.forEach{(k,v)->put(k,v)}}
    private fun find(text:String,pattern:String)=Regex(pattern).find(text)?.groupValues?.get(1)
    fun packageInfo(name:String,text:String):JSONObject = obj("packageName" to name).apply {
        for(key in listOf("versionName","installerPackageName","minSdk","targetSdk","codePath","dataDir"))find(text,"$key=([^\\s]+)")?.let{put(key,it)}
        find(text,"versionCode=(\\d+)")?.let{put("versionCode",it)}
        for(key in listOf("firstInstallTime","lastUpdateTime"))find(text,"$key=([^\\n\\r]+)")?.let{put(key,it.trim())}
    }
    fun permissions(text:String):List<JSONObject> {
        var runtime: Boolean?=null
        return buildList {
            for(line in text.lines()) {
                if(line.contains("runtime permissions:")){runtime=true;continue}
                if(line.contains("install permissions:")){runtime=false;continue}
                if(runtime==null||!line.contains(':'))continue
                add(obj("name" to line.substringBefore(':').trim(),"granted" to line.contains("granted=true"),"dangerous" to runtime))
            }
        }
    }
    fun displays(text:String):JSONArray = JSONArray(text.lines().filter{it.contains("DisplayDeviceInfo{")}.mapNotNull { line ->
        val size=Regex("(\\d+) x (\\d+)").find(line)?:return@mapNotNull null
        obj("width" to (size?.groupValues?.get(1)?.toIntOrNull()?:-1),"height" to (size?.groupValues?.get(2)?.toIntOrNull()?:-1),"density" to (find(line,"density (\\d+)")?.toIntOrNull()?:-1),"rotation" to (find(line,"rotation (\\d+)")?.toIntOrNull()?:0),"refreshRate" to (find(line,"([\\d.]+) fps")?.toDoubleOrNull()?:-1))
    })
    fun settings(text:String,filter:String?):JSONObject=JSONObject().apply {
        for(line in text.lines()) {val split=line.indexOf('=');if(split>0&&(filter==null||line.substring(0,split).contains(filter)))put(line.substring(0,split),line.substring(split+1))}
    }
    fun users(text:String):JSONArray=JSONArray(text.lines().mapNotNull{line->Regex("UserInfo\\{(\\d+):([^:]+):([^}]+)\\}").find(line)?.let{m->obj("userId" to m.groupValues[1].toInt(),"name" to m.groupValues[2],"flags" to m.groupValues[3],"isRunning" to line.contains("running"))}})
    fun network(pkg:String,uid:Int,text:String):JSONObject {
        var selected=false;var rx=0L;var tx=0L
        for(line in text.lines()) {
            find(line,"uid=(\\d+)")?.let{selected=it.toIntOrNull()==uid}
            if(selected){rx+=find(line,"rb=(\\d+)")?.toLongOrNull()?:0;tx+=find(line,"tb=(\\d+)")?.toLongOrNull()?:0}
        }
        return obj("package" to pkg,"uid" to uid,"rx_bytes" to rx,"tx_bytes" to tx)
    }
    fun notifications(text:String,filter:String?):JSONArray=JSONArray(text.lines().filter{it.contains("NotificationRecord(")}.mapNotNull{line->
        val match=Regex("pkg=([^\\s]+).*id=(\\d+).*tag=([^\\s]+)").find(line)?:return@mapNotNull null
        val pkg=match.groupValues[1];if(filter!=null&&pkg!=filter)return@mapNotNull null
        obj("packageName" to pkg,"id" to match.groupValues[2].toInt(),"tag" to match.groupValues[3])
    })
    fun channels(text:String,pkg:String):JSONArray {
        return JSONArray(buildList<JSONObject> {
            for(line in text.lines()) {
                val match=Regex("NotificationChannel\\{id=([^,]+), name=([^,]+), importance=(\\d+)").find(line)?:continue
                add(obj("id" to match.groupValues[1],"name" to match.groupValues[2],"importance" to match.groupValues[3].toInt()))
            }
        })
    }
    fun battery(text:String):JSONObject=JSONObject().apply {
        for(line in text.lines()) {val split=line.indexOf(':');if(split>=0)put(line.substring(0,split).trim().lowercase().replace(' ','_'),line.substring(split+1).trim())}
    }
}
