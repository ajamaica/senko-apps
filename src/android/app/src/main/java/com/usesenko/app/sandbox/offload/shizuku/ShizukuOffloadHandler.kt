package com.usesenko.app.sandbox.offload

import android.content.Context
import com.usesenko.app.offload.ShizukuManager
import com.usesenko.app.sandbox.NativeOffloadHandler
import com.usesenko.app.sandbox.NativeOffloadRequest
import com.usesenko.app.sandbox.NativeOffloadResult
import org.json.JSONArray
import org.json.JSONObject

/** Converts the public system-control commands into permission-gated Shizuku operations. */
class ShizukuOffloadHandler(private val context: Context) : NativeOffloadHandler {
    override fun handle(request: NativeOffloadRequest): NativeOffloadResult =
        sheetRefusal(request.argv.drop(1), com.usesenko.app.publish.PublishSheetPending.active) ?: Command(request).execute()

    private class Command(val request: NativeOffloadRequest) {
        val raw = request.argv.drop(1)
        val group = raw.firstOrNull().orEmpty()
        val verb = raw.getOrNull(1)
        val args = OffloadArgs(raw.drop(if(group=="exec")1 else 2), SHIZUKU_BOOLEAN_FLAGS)
        val words = args.positional
        val format = args.get("format") ?: "text"
        val user get() = args.get("user")?.let { listOf("--user", it) } ?: emptyList()
        fun obj(vararg pairs: Pair<String, Any?>) = JSONObject().apply { pairs.forEach { (k,v) -> put(k,v) } }
        fun text(value: String, code: Int = 0) = NativeOffloadResult(code, value)
        fun help(name: String = group) = text(ShizukuHelp.pages.getValue(name))
        fun result(data: Any? = null, code: String? = null, message: String? = null): NativeOffloadResult = shizukuReply(args,data,code,message)
        fun fail(message: String, code: String = "OPERATION_FAILED") = result(code=code,message=message)
        fun requireWords(count: Int, usage: String, nonblank: Int = count) { if(words.size < count || words.take(nonblank).any{it.isBlank()})throw Invalid(usage) }
        fun process(argv: List<String>, timeout: Long = 5000) = ShizukuManager.runProcess(argv.toTypedArray(), timeoutMs=timeout)
        fun checked(argv: List<String>, timeout: Long = 5000, error: String = "OPERATION_FAILED"): ShizukuManager.ProcessResult {
            val value = process(argv,timeout)
            if(value.exitCode!=0)throw Failed(error,value.combined.ifBlank{if(error=="PACKAGE_NOT_FOUND")""else"command failed (exitCode=${value.exitCode})"})
            return value
        }
        fun unknown(): NativeOffloadResult = text("$group: unknown subcommand '$verb'\n"+ShizukuHelp.pages.getValue(group),2)
        fun execute(): NativeOffloadResult {
            if (group in listOf("", "help", "--help", "-h")) return help("main")
            if(group=="--version")return text("android-shizuku-cli 1.0 (T322)")
            if (group == "service") return service()
            if (!OffloadGate.allow("shizuku_cli","android-shizuku-cli",request)) return fail("Agent is not allowed to use android-shizuku-cli. Open Settings → Permissions → Integrations to change.","PERMISSION_DENIED")
            // From here on the agent has had the shell, whatever is switched off later.
            com.usesenko.app.offload.OffloadPermissionManager.markShizukuGranted()
            ShizukuManager.refresh()
            when (ShizukuManager.snapshot.value.state) {
                ShizukuManager.State.NOT_INSTALLED -> return fail("Shizuku is not installed. Open Settings → Permissions → Shizuku.","SERVICE_NOT_RUNNING")
                ShizukuManager.State.NOT_RUNNING -> return fail("Shizuku service is not running. Start it via adb or root, then retry.","SERVICE_NOT_RUNNING")
                ShizukuManager.State.NEED_PERMISSION -> return fail("Senko is not authorized for Shizuku. Grant permission in Settings → Permissions → Shizuku.","PERMISSION_DENIED")
                ShizukuManager.State.READY -> Unit
            }
            if (group !in ShizukuHelp.pages) return text("android-shizuku-cli: unknown subcommand '$group'.\n  - Try `android-shizuku-cli exec $group ${raw.drop(1).joinToString(" ")}` to run as a raw shell command.\n  - Run `android-shizuku-cli` with no args to see available subcommands.\n",2)
            if (verb == null || verb in listOf("help","--help","-h")) return help()
            return try {
                when(group) {
                    "exec" -> executeShell()
                    "package" -> packages()
                    "permission" -> permissions()
                    "activity" -> activity()
                    "display" -> display()
                    "settings" -> settings()
                    "user" -> users()
                    "network" -> network()
                    "input" -> input()
                    "notification" -> notifications()
                    "file" -> files()
                    "device" -> device()
                    else -> unknown()
                }
            } catch (e: Invalid) { fail(e.message.orEmpty(),"INVALID_ARGS") }
              catch (e: Failed) { fail(e.message.orEmpty(),e.code) }
              catch (e: Throwable) { fail(e.message ?: e.javaClass.simpleName) }
        }
        fun service(): NativeOffloadResult {
            val state=ShizukuManager.snapshot.value
            return when(verb) {
                null,"status" -> result(obj("state" to state.state.name,"running" to (state.state in listOf(ShizukuManager.State.READY,ShizukuManager.State.NEED_PERMISSION)),"authorized" to (state.state==ShizukuManager.State.READY),"version" to state.version,"uid" to state.uid,"startup_type" to if(state.uid==0)"root"else"adb"))
                "ping" -> if(state.state==ShizukuManager.State.READY)text("OK Shizuku service is running (uid=${state.uid}, version=${state.version})\n")else text("FAIL Shizuku service is not READY (state=${state.state})\n",1)
                "--help","-h","help" -> help()
                else -> unknown()
            }
        }
        fun executeShell(): NativeOffloadResult {
            val command=raw.drop(1).joinToString(" ")
            val value=process(listOf("sh","-c",command),args.getLong("timeout-ms")?:30000)
            val data=obj("command" to command,"exitCode" to value.exitCode,"stdout" to value.stdout,"stderr" to value.stderr,"combined" to value.combined)
            return result(data,if(value.exitCode==0)null else "OPERATION_FAILED",value.combined.ifBlank{"exec `$command` failed (exitCode=${value.exitCode})"}).let { NativeOffloadResult(value.exitCode,it.output) }
        }
        fun packages(): NativeOffloadResult {
            if(verb=="list") {
                val command=mutableListOf("pm","list","packages")
                if(args.hasFlag("system"))command+="-s"
                if(args.hasFlag("third-party","3"))command+="-3"
                if(args.hasFlag("disabled"))command+="-d"
                command+=user;args.get("filter")?.let{command+=it}
                val names=checked(command).stdout.lines().map{it.removePrefix("package:")}.filter{it.isNotBlank()}
                return when(format){"json"->result(JSONArray(names.map{obj("packageName" to it)}));"csv"->text("packageName\n"+names.joinToString("\n")+"\n");else->text(names.joinToString("\n",postfix=if(names.isEmpty())""else"\n"))}
            }
            if(verb !in listOf("info","install","uninstall","enable","disable","clear","path"))return unknown()
            requireWords(1,if(verb=="install")"package install <apkPath>"else"package $verb <packageName>")
            val name=words[0];if(name.isBlank())throw Invalid(if(verb=="install")"package install <apkPath>"else"package $verb <packageName>")
            if(verb=="info")return result(ShizukuOutput.packageInfo(name,checked(listOf("dumpsys","package",name),10000,"PACKAGE_NOT_FOUND").stdout))
            if(verb=="path") {
                val paths=checked(listOf("pm","path",name),error="PACKAGE_NOT_FOUND").stdout.lines().filter{it.isNotBlank()}.map{it.removePrefix("package:")}
                return if(format=="json")result(JSONArray(paths))else text(paths.joinToString("\n")+"\n")
            }
            val command=mutableListOf("pm",when(verb){"disable"->"disable-user";else->verb!!})
            if(verb=="install"){command+="-r";if(args.hasFlag("downgrade"))command+="-d";if(args.hasFlag("grant-permissions"))command+="-g"}
            if(verb=="uninstall"&&args.hasFlag("keep-data","k"))command+="-k"
            command+=user;command+=name
            if(verb=="clear"&&args.hasFlag("cache-only")){command.clear();command+=listOf("pm","trim-caches","1G")}
            val response=process(command,when(verb){"install"->60000;"uninstall"->30000;"clear"->15000;else->5000})
            if(response.exitCode!=0 || (verb in listOf("install","uninstall")&&!response.stdout.contains("Success")))return fail(response.combined.ifBlank{if(verb in listOf("install","uninstall"))"$verb failed"else"command failed (exitCode=${response.exitCode})"})
            return result(when(verb){"install"->obj("installed" to name);"uninstall"->obj("uninstalled" to name);"clear"->obj("cleared" to name);else->obj("package" to name,"state" to if(verb=="enable")"enabled"else"disabled")})
        }
        fun permissions(): NativeOffloadResult {
            when(verb) {
                "list"->{requireWords(1,"permission list <packageName>");val rows=ShizukuOutput.permissions(checked(listOf("dumpsys","package",words[0]),10000,"PACKAGE_NOT_FOUND").stdout).filter{(!args.hasFlag("granted")||it.getBoolean("granted"))&&(!args.hasFlag("denied")||!it.getBoolean("granted"))&&(!args.hasFlag("dangerous")||it.getBoolean("dangerous"))};return if(format=="json")result(JSONArray(rows))else text(rows.joinToString(""){(if(it.getBoolean("granted"))"✓ "else"✗ ")+it.getString("name")+"\n"})}
                "grant","revoke"->{requireWords(2,"permission $verb <pkg> <permission>");checked(listOf("pm",verb!!)+user+words.take(2));return result(obj("package" to words[0],"permission" to words[1],"granted" to (verb=="grant")))}
                "appops"->{requireWords(3,"permission appops <pkg> <op> <mode>",0);checked(listOf("appops","set")+words.take(3));return result(obj("package" to words[0],"op" to words[1],"mode" to words[2]))}
                else->return unknown()
            }
        }
        fun intentExtras(): List<String> = buildList {
            for((key,flag)in listOf("extra-string" to "--es","extra-int" to "--ei"))args.get(key)?.split(';')?.forEach { val pair=it.split('=',limit=2);if(pair.size==2)addAll(listOf(flag,pair[0],pair[1])) }
        }
        fun activity(): NativeOffloadResult = when(verb) {
            "start"->{val command=mutableListOf("am","start","-W");for((key,flag)in listOf("action" to "-a","data" to "-d","package" to "-p","component" to "-n"))args.get(key)?.let{command+=listOf(flag,it)};command+=user;command+=intentExtras();result(obj("status" to "started","output" to checked(command,15000).stdout))}
            "force-stop","kill"->{requireWords(1,"activity $verb <pkg>");checked(listOf("am",verb!!)+(if(verb=="force-stop")user else emptyList())+words.take(1));result(obj((if(verb=="kill")"killed"else"stopped") to words[0]))}
            "broadcast"->{requireWords(1,"activity broadcast <action>");val command=listOf("am","broadcast","-a",words[0])+user+(args.get("package")?.let{listOf("-p",it)}?:emptyList())+intentExtras();result(obj("broadcast" to words[0],"output" to checked(command).stdout))}
            "top"->RetainedShizukuActivity.handle(args)
            else->unknown()
        }
        fun display(): NativeOffloadResult = when(verb) {
            "list"->result(ShizukuOutput.displays(checked(listOf("dumpsys","display"),6000).stdout))
            "set"->{val data=JSONObject();args.getInt("density")?.let{data.put("density",process(listOf("wm","density",it.toString())).exitCode==0)};val width=args.getInt("width");val height=args.getInt("height");if(width!=null&&height!=null)data.put("size",process(listOf("wm","size","${width}x$height")).exitCode==0);if(data.keys().asSequence().any{!data.getBoolean(it)})fail("one or more `wm` calls failed: $data")else result(data)}
            "reset"->{val size=process(listOf("wm","size","reset"));val density=process(listOf("wm","density","reset"));if(size.exitCode==0&&density.exitCode==0)result(obj("reset" to true))else fail("size:${size.combined} density:${density.combined}")}
            else->unknown()
        }
        fun settings(): NativeOffloadResult {
            if(verb !in listOf("get","set","delete","list"))return unknown()
            val count=when(verb){"list"->1;"set"->3;else->2}
            val usage=when(verb){"get"->"settings get <global|secure|system> <key>";"list"->"settings list <global|secure|system>";"set"->"settings set <ns> <key> <value>";else->"settings delete <ns> <key>"}
            requireWords(count,usage,if(verb=="set")2 else count);if(words[0] !in listOf("global","secure","system"))throw Invalid(usage)
            val response=process(listOf("settings",if(verb=="set")"put"else verb!!)+words.take(count),if(verb=="list")8000 else 5000)
            if(response.exitCode!=0)return fail(response.combined.ifBlank { when(verb) {
                "get" -> "settings ${words[0]} key='${words[1]}' does not exist or is not readable (exitCode=${response.exitCode}). Try `android-shizuku-cli settings list ${words[0]}` to see available keys."
                "list" -> "settings list ${words[0]} failed (exitCode=${response.exitCode})"
                else -> "settings ${if(verb=="set")"put"else"delete"} ${words[0]} ${words[1]} failed (exitCode=${response.exitCode})"
            } })
            return result(when(verb){"get"->obj("key" to words[1],"value" to response.stdout.trim());"set"->obj("key" to words[1],"value" to words[2]);"delete"->obj("deleted" to words[1]);else->ShizukuOutput.settings(response.stdout,args.get("filter"))})
        }
        fun users(): NativeOffloadResult {
            if(verb=="list")return result(ShizukuOutput.users(checked(listOf("pm","list","users")).stdout))
            if(verb !in listOf("create","remove","switch","start","stop"))return unknown()
            requireWords(1,if(verb=="create")"user create <name>"else"user $verb <userId>")
            val command=mutableListOf(if(verb in listOf("create","remove"))"pm"else"am","$verb-user")
            if(verb=="create"){if(args.hasFlag("managed-profile"))command+="--profileOf";if(args.hasFlag("guest"))command+="--guest"}
            command+=words[0];val response=checked(command)
            val key=mapOf("create" to "created","remove" to "removed","switch" to "switched","start" to "started","stop" to "stopped").getValue(verb!!)
            return result(obj(key to if(verb=="create")response.stdout.trim()else words[0]))
        }
        fun uid(pkg: String): Int = Regex("userId=(\\d+)").find(process(listOf("dumpsys","package",pkg),6000).stdout)?.groupValues?.get(1)?.toIntOrNull()?:0
        fun network(): NativeOffloadResult {
            if(verb !in listOf("restrict","allow","stats"))return unknown()
            requireWords(1,"network $verb <pkg>");val pkg=words[0]
            if(verb=="stats"){val dump=checked(listOf("dumpsys","netstats","detail"),10000).stdout;return result(ShizukuOutput.network(pkg,uid(pkg),dump))}
            val data=JSONObject();val all=args.hasFlag("all");val restrict=verb=="restrict"
            if(all||args.hasFlag("background"))data.put("background",process(listOf("appops","set",pkg,"RUN_ANY_IN_BACKGROUND",if(restrict)"ignore"else"allow")).exitCode==0)
            for((flag,policy)in listOf("wifi" to "whitelist","data" to "blacklist"))if(all||args.hasFlag(flag))data.put(flag,process(listOf("cmd","netpolicy",if(restrict)"add"else"remove","restrict-background-$policy",uid(pkg).toString())).exitCode==0)
            return result(data)
        }
        fun input(): NativeOffloadResult {
            val command=mutableListOf("input");val data=when(verb) {
                "tap"->{requireWords(2,"input tap <x> <y>");command+=listOf("tap")+words.take(2);obj("tap" to words.take(2).joinToString(","))}
                "swipe"->{requireWords(4,"input swipe <x1> <y1> <x2> <y2>",0);command+=listOf("swipe")+words.take(4);args.get("duration")?.let{command+=it};obj("swipe" to JSONArray(words.take(4)))}
                "key"->{requireWords(1,"input key <keycode>");command+="keyevent";if(args.hasFlag("long-press"))command+="--longpress";command+=words[0];obj("key" to words[0])}
                "text"->{requireWords(1,"input text <text>",0);val value=words.joinToString(" ");if(value.isBlank())throw Invalid("input text <text>");command+=listOf("text",value.replace(" ","%"));obj("text" to value)}
                else->return unknown()
            };checked(command);return result(data)
        }
        fun notifications(): NativeOffloadResult = when(verb) {
            "list"->result(ShizukuOutput.notifications(checked(listOf("dumpsys","notification","--noredact"),8000).stdout,args.get("package")))
            "dismiss"->{val pkg=args.get("package");val id=args.get("id");val all=args.hasFlag("all");if(!all&&pkg==null&&id==null)throw Invalid("notification dismiss --all | --package <pkg> | --id <id>");checked(if(all)listOf("cmd","notification","cancel_all")else listOf("cmd","notification","cancel",pkg?:id!!));result(if(all)obj("cancelled" to "all")else if(pkg!=null)obj("cancelled" to pkg)else obj("cancelled_id" to id))}
            "channel"->{requireWords(2,"notification channel list <pkg> | set <pkg> <channelId> [--block|--unblock|--importance N]",0);val pkg=words[1];if(words[0]=="list")result(ShizukuOutput.channels(checked(listOf("dumpsys","notification"),8000).stdout,pkg))else {
                if(words[0]!="set")throw Invalid("notification channel list|set")
                requireWords(3,"notification channel set <pkg> <channelId>",0)
                val importance=args.get("importance");val command=when{args.hasFlag("block")->listOf("set_bubbles",pkg,"0");args.hasFlag("unblock")->listOf("set_bubbles",pkg,"1");importance!=null->listOf("set_channel_importance",pkg,words[2],importance);else->throw Invalid("channel set requires --block/--unblock/--importance")};checked(listOf("cmd","notification")+command);result(obj("package" to pkg,"channel" to words[2]))}}
            else->unknown()
        }
        fun files(): NativeOffloadResult {
            if(verb !in listOf("ls","pull","push","rm"))return unknown()
            requireWords(if(verb in listOf("pull","push"))2 else 1,if(verb in listOf("pull","push"))"file $verb <src> <dst>"else"file $verb <path>")
            return when(verb){
                "ls"->{val command=mutableListOf("ls",if(args.hasFlag("long","l"))"-la"else"-1");if(args.hasFlag("recursive","r"))command+="-R";command+=words[0];text(checked(command,8000).stdout+"\n")}
                "rm"->{checked(listOf("rm",if(args.hasFlag("recursive","r"))"-rf"else"-f",words[0]));result(obj("removed" to words[0]))}
                else->{checked(listOf("cp","-r")+words.take(2),30000);result(obj("src" to words[0],"dst" to words[1]))}
            }
        }
        fun device(): NativeOffloadResult = when(verb) {
            "info"->result(obj("manufacturer" to android.os.Build.MANUFACTURER,"model" to android.os.Build.MODEL,"brand" to android.os.Build.BRAND,"sdkInt" to android.os.Build.VERSION.SDK_INT,"androidVersion" to android.os.Build.VERSION.RELEASE,"buildId" to android.os.Build.ID))
            "battery"->result(ShizukuOutput.battery(checked(listOf("dumpsys","battery")).stdout))
            "usage"->{val data=checked(listOf("dumpsys","usagestats"),10000).stdout;val pkg=args.get("package");val lines=data.lines().filter{pkg==null||it.contains(pkg)};text((args.getInt("top")?.let{lines.take(it)}?:lines).joinToString("\n")+"\n")}
            else->unknown()
        }
    }
    private class Invalid(message: String): Exception(message)
    private class Failed(val code: String,message: String): Exception(message)
    companion object {
        private val harmlessWhileASheetWaits = setOf("", "help", "--help", "-h", "--version", "service")

        /**
         * While a publish sheet waits for the person, this tool does nothing but describe itself.
         * It runs as the system shell: `input` and `exec` can tap the sheet's button outright, and
         * nearly every other group (settings, permissions, packages, activities, display) can be
         * turned into a tap or move the button under a finger. So the whole tool waits, not a list
         * of verbs that someone has to keep complete.
         */
        internal fun sheetRefusal(arguments: List<String>, sheetPending: Boolean): NativeOffloadResult? {
            if (!sheetPending || arguments.firstOrNull().orEmpty() in harmlessWhileASheetWaits) return null
            return shizukuReply(
                OffloadArgs(arguments.drop(1), SHIZUKU_BOOLEAN_FLAGS), code = "CONSENT_PENDING",
                message = "A publish sheet is waiting for the person's answer. android-shizuku-cli cannot be used until they answer it.",
            )
        }

        internal val SHIZUKU_BOOLEAN_FLAGS = setOf("system","third-party","3","disabled","replace","r","downgrade","grant-permissions","keep-data","k","cache-only","granted","denied","dangerous","managed-profile","guest","all","background","wifi","long-press","block","unblock","long","l","recursive")
    }
}
