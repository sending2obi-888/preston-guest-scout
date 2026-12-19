package com.prestonmotor.preston_guest_scout

import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Context
import android.util.Base64
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Date
import java.util.Locale
import java.util.TimeZone
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Native Kotlin background inventory & Recall Watch scanner so Android 10–15 devices can check:
 * - prestonmotor.com inventory at 7:30 AM & 2:00 PM (or periodically in the background)
 * - NHTSA & live VIN open recalls for vehicles on Recall Watch twice daily at 8:30 AM & 2:00 PM
 * without requiring a foreground Activity, posting heads-up Android notifications and adding
 * same-day guest call appointments to the calendar when a recall fix becomes available.
 */
object NativeBackgroundMatchScanner {
    private const val PRESTON_BASE = "https://www.prestonmotor.com"
    private const val VPIC_BASE = "https://vpic.nhtsa.dot.gov/api/vehicles"
    private const val NHTSA_API_BASE = "https://api.nhtsa.gov"
    private const val PRESTON_AUTOCHECK_URL = "https://www.prestonmotor.com/autocheck.aspx"
    private const val PRESTON_AUTOCHECK_ACCOUNT = "NQAyADAAOAA2ADYAOAA%3d"
    private val isScanning = AtomicBoolean(false)
    private val isScanningRecallWatch = AtomicBoolean(false)
    private val storeLock = Any()

    fun runBackgroundScan(
        context: Context,
        slotLabel: String = "Scheduled Background Search",
        scanMode: String = DailySearchAlarmReceiver.SCAN_MODE_INVENTORY_ONLY
    ): Int {
        if (!isScanning.compareAndSet(false, true)) return 0
        var postedTotal = 0
        try {
            val storeFile = File(context.filesDir, MainActivity.STORE_FILENAME)
            if (!storeFile.exists()) return 0
            val rawText = storeFile.readText()
            if (rawText.isBlank()) return 0

            val root = JSONObject(rawText)
            val guestsArr = root.optJSONArray("guests") ?: return 0
            val matchesArr = root.optJSONArray("matches") ?: JSONArray()
            val notifsArr = root.optJSONArray("notifications") ?: JSONArray()

            // Index existing matches and notifications
            val existingVinsByGuest = HashMap<String, MutableSet<String>>()
            for (i in 0 until matchesArr.length()) {
                val m = matchesArr.optJSONObject(i) ?: continue
                val gid = m.optString("guestId", "")
                val vin = m.optString("vin", "").trim()
                if (gid.isNotEmpty() && vin.isNotEmpty()) {
                    existingVinsByGuest.getOrPut(gid) { LinkedHashSet() }.add(vin)
                }
            }

            val existingNotifKeys = HashSet<String>()
            for (i in 0 until notifsArr.length()) {
                val n = notifsArr.optJSONObject(i) ?: continue
                existingNotifKeys.add("${n.optString("guestId", "")}::${n.optString("vin", "")}")
            }

            val isoFmt = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss.SSS'Z'", Locale.US).apply {
                timeZone = TimeZone.getTimeZone("UTC")
            }
            val nowIso = isoFmt.format(Date())

            var storeMutated = false
            var notificationsPosted = 0
            val newNotifsToPrepend = mutableListOf<JSONObject>()
            val delistedObj = root.optJSONObject("delistedWebsiteVins") ?: JSONObject()
            var currentMatchesList = mutableListOf<JSONObject>()
            for (i in 0 until matchesArr.length()) {
                matchesArr.optJSONObject(i)?.let { currentMatchesList.add(it) }
            }

            for (gi in 0 until guestsArr.length()) {
                val guest = guestsArr.optJSONObject(gi) ?: continue
                if (!guest.optBoolean("active", true)) continue
                val guestId = guest.optString("id", "").trim()
                val guestName = guest.optString("name", "Guest").trim().ifEmpty { "Guest" }
                val guestPhone = guest.optString("phone", "").trim()
                if (guestId.isEmpty()) continue

                // STRICT RULE: Only notify AFTER the guest's first initial search has completed!
                val hadCompletedInitialSearch = guest.optBoolean("initialSearchCompleted", false) ||
                    guest.optString("lastSearchedAt", "").trim().isNotEmpty()
                if (!hadCompletedInitialSearch) continue

                val seenSet = LinkedHashSet<String>()
                existingVinsByGuest[guestId]?.let { seenSet.addAll(it) }
                val rawSeen = guest.optJSONArray("seenMatchVins")
                if (rawSeen != null) {
                    for (si in 0 until rawSeen.length()) {
                        val sv = rawSeen.optString(si, "").trim()
                        if (sv.isNotEmpty()) seenSet.add(sv)
                    }
                }

                val targets = mutableListOf<JSONObject>()
                val rawTargets = guest.optJSONArray("vehicleTargets")
                if (rawTargets != null && rawTargets.length() > 0) {
                    for (ti in 0 until rawTargets.length()) {
                        rawTargets.optJSONObject(ti)?.let { targets.add(it) }
                    }
                } else {
                    targets.add(guest)
                }

                val matchedByVin = LinkedHashMap<String, Pair<JSONObject, JSONObject>>()
                var allTargetsSucceeded = targets.isNotEmpty()
                for (target in targets) {
                    val fetchRes = fetchCandidatesForTarget(target)
                    if (!fetchRes.second) {
                        allTargetsSucceeded = false
                    } else {
                        target.put("lastSearchedAt", nowIso)
                    }
                    for (cand in fetchRes.first) {
                        if (matchesTargetCriteria(target, cand)) {
                            val vin = cand.optString("vin", "").trim()
                            if (vin.isNotEmpty() && !matchedByVin.containsKey(vin)) {
                                matchedByVin[vin] = Pair(cand, target)
                            }
                        }
                    }
                }

                var guestChanged = false
                if (allTargetsSucceeded) {
                    val matchedUpper = matchedByVin.keys.map { it.uppercase(Locale.US) }.toHashSet()
                    val nextList = mutableListOf<JSONObject>()
                    for (existingMatch in currentMatchesList) {
                        if (existingMatch.optString("guestId", "") != guestId) {
                            nextList.add(existingMatch)
                            continue
                        }
                        val eVin = existingMatch.optString("vin", "").trim()
                        val isThirdPartySelected = existingMatch.optBoolean("isThirdPartyCandidate", false) &&
                            existingMatch.optBoolean("isSelectedCandidate", false)
                        val isManuallyLinkedSelected = existingMatch.optBoolean("isManuallyLinked", false) &&
                            existingMatch.optBoolean("isSelectedCandidate", false)
                        val pair = matchedByVin[eVin] ?: matchedByVin.entries.firstOrNull {
                            it.key.equals(eVin, ignoreCase = true)
                        }?.value
                        if (pair == null || !matchedUpper.contains(eVin.uppercase(Locale.US))) {
                            if (isThirdPartySelected || isManuallyLinkedSelected) {
                                nextList.add(existingMatch)
                            } else {
                                guestChanged = true
                                storeMutated = true
                            }
                        } else {
                            val liveV = pair.first
                            if (liveV.has("price")) existingMatch.put("price", liveV.optDouble("price"))
                            if (liveV.has("msrp")) existingMatch.put("msrp", liveV.optDouble("msrp"))
                            existingMatch.put(
                                "location",
                                liveV.optString("location", existingMatch.optString("location", "Preston Automotive Group"))
                            )
                            existingMatch.put("mileage", liveV.optInt("mileage", existingMatch.optInt("mileage", 0)))
                            val livePhoto = liveV.optString("photoUrl", "")
                            if (livePhoto.isNotEmpty()) existingMatch.put("photoUrl", livePhoto)
                            val liveUrl = liveV.optString("listingUrl", "")
                            if (liveUrl.isNotEmpty()) existingMatch.put("listingUrl", liveUrl)
                            existingMatch.put("lastSeenAt", nowIso)
                            delistedObj.remove(eVin.uppercase(Locale.US))
                            nextList.add(existingMatch)
                        }
                    }
                    currentMatchesList = nextList
                    guest.put("lastFullScanAt", nowIso)
                }

                for ((vin, pair) in matchedByVin) {
                    val v = pair.first
                    val target = pair.second
                    delistedObj.remove(vin.uppercase(Locale.US))
                    val alreadyStoredForGuest = currentMatchesList.any {
                        it.optString("guestId", "") == guestId &&
                            it.optString("vin", "").equals(vin, ignoreCase = true)
                    }
                    val isBrandNewVin = seenSet.add(vin)
                    if (alreadyStoredForGuest) continue

                    guestChanged = true
                    storeMutated = true

                    val matchObj = JSONObject().apply {
                        put("id", "match-${System.currentTimeMillis()}-$vin")
                        put("guestId", guestId)
                        put("vin", vin)
                        put("stockNumber", v.optString("stockNumber", ""))
                        put("title", v.optString("title", ""))
                        if (v.has("year")) put("year", v.optInt("year"))
                        put("make", v.optString("make", ""))
                        put("model", v.optString("model", ""))
                        put("trim", v.optString("trim", ""))
                        put("condition", v.optString("condition", ""))
                        if (v.has("price")) put("price", v.optDouble("price"))
                        if (v.has("msrp")) put("msrp", v.optDouble("msrp"))
                        put("location", v.optString("location", "Preston Automotive Group"))
                        put("mileage", v.optInt("mileage", 0))
                        put("drivetrain", v.optString("drivetrain", ""))
                        put("engine", v.optString("engine", ""))
                        put("doors", v.optString("doors", ""))
                        put("bedLength", v.optString("bedLength", ""))
                        put("bodyStyle", v.optString("bodyStyle", ""))
                        put("exteriorColor", v.optString("exteriorColor", ""))
                        put("interiorColor", v.optString("interiorColor", ""))
                        put("photoUrl", v.optString("photoUrl", ""))
                        put("listingUrl", v.optString("listingUrl", PRESTON_BASE))
                        put("matchedFeatures", JSONArray())
                        put("allHighlights", v.optJSONArray("highlights") ?: JSONArray())
                        put(
                            "agentSummary",
                            "Verified match found during $slotLabel on prestonmotor.com."
                        )
                        put("matchScore", 90)
                        put("foundAt", nowIso)
                        put("searchSlot", slotLabel)
                        put("lastSeenAt", nowIso)
                        put("targetId", target.optString("id", ""))
                        put("targetLabel", buildTargetLabel(target))
                    }
                    currentMatchesList.add(matchObj)

                    val notifKey = "$guestId::$vin"
                    if (isBrandNewVin && existingNotifKeys.add(notifKey)) {
                        val makeStr = v.optString("make", "")
                        val modelStr = v.optString("model", "")
                        val titleStr = v.optString("title", "")
                        val modelLabel = extractVehicleModelLabel(makeStr, modelStr, titleStr)
                        val message = "$guestName - Match Found - $modelLabel"
                        val notifStrId = "notif-${System.currentTimeMillis()}-$vin"
                        val priceVal = if (v.has("price")) v.optDouble("price") else null
                        val locStr = v.optString("location", "Preston Automotive Group")

                        val notifObj = JSONObject().apply {
                            put("id", notifStrId)
                            put("guestId", guestId)
                            put("guestName", guestName)
                            put("guestPhone", guestPhone)
                            put("vin", vin)
                            put("vehicleModel", modelLabel)
                            put("vehicleTitle", titleStr)
                            put("message", message)
                            put("location", locStr)
                            if (priceVal != null && priceVal > 0) put("price", priceVal)
                            put("createdAt", nowIso)
                            put("read", false)
                        }
                        newNotifsToPrepend.add(notifObj)

                        if (notificationsPosted < 8) {
                            val posted = MatchNotificationHelper.postMatchNotification(
                                context = context,
                                notifId = notifStrId.hashCode() and 0x7fffffff,
                                guestId = guestId,
                                guestName = guestName,
                                guestPhone = guestPhone,
                                vehicleModel = modelLabel,
                                vehicleTitle = titleStr,
                                price = priceVal,
                                location = locStr,
                                fallbackTitle = message
                            )
                            if (posted) notificationsPosted++
                        }
                    }
                }

                if (guestChanged || allTargetsSucceeded) {
                    val updatedSeenJson = JSONArray()
                    seenSet.forEach { updatedSeenJson.put(it) }
                    guest.put("seenMatchVins", updatedSeenJson)
                    guest.put("lastSearchedAt", nowIso)
                    if (guestChanged) {
                        guest.put("updatedAt", nowIso)
                    }
                }
            }

            // Direct ?Vin= batch verification across ALL remaining stored matches (including paused guests)
            // so any vehicle no longer on prestonmotor.com is immediately purged from every search.
            val allRemainingVins = currentMatchesList
                .map { it.optString("vin", "").trim().uppercase(Locale.US) }
                .filter { it.length >= 8 }
                .distinct()
            if (allRemainingVins.isNotEmpty()) {
                val verifyRes = verifyVinsOnWebsite(allRemainingVins)
                if (verifyRes.first) {
                    val liveSet = verifyRes.second.keys
                    val delistedSet = allRemainingVins.filter { !liveSet.contains(it) }.toHashSet()
                    if (delistedSet.isNotEmpty()) {
                        val affectedGuestIds = HashSet<String>()
                        val filteredMatches = mutableListOf<JSONObject>()
                        for (m in currentMatchesList) {
                            val mv = m.optString("vin", "").trim().uppercase(Locale.US)
                            if (delistedSet.contains(mv)) {
                                delistedObj.put(mv, nowIso)
                                val gid = m.optString("guestId", "").trim()
                                if (gid.isNotEmpty()) affectedGuestIds.add(gid)
                                storeMutated = true
                            } else {
                                filteredMatches.add(m)
                            }
                        }
                        currentMatchesList = filteredMatches
                        for (gi in 0 until guestsArr.length()) {
                            val gObj = guestsArr.optJSONObject(gi) ?: continue
                            if (affectedGuestIds.contains(gObj.optString("id", ""))) {
                                gObj.put("updatedAt", nowIso)
                            }
                        }
                    }
                }
            }

            if (storeMutated) {
                val finalMatchesArr = JSONArray()
                for (m in currentMatchesList) finalMatchesArr.put(m)
                val mergedNotifs = JSONArray()
                for (n in newNotifsToPrepend) mergedNotifs.put(n)
                for (i in 0 until notifsArr.length()) {
                    notifsArr.optJSONObject(i)?.let { mergedNotifs.put(it) }
                }
                root.put("matches", finalMatchesArr)
                root.put("delistedWebsiteVins", delistedObj)
                root.put("notifications", mergedNotifs)
                synchronized(storeLock) {
                    storeFile.writeText(root.toString())
                }
                refreshWidgetCounts(context, guestsArr, finalMatchesArr)
            }

            postedTotal += notificationsPosted
        } catch (_: Exception) {
            return postedTotal
        } finally {
            isScanning.set(false)
        }

        if (scanMode == DailySearchAlarmReceiver.SCAN_MODE_INVENTORY_AND_RECALL_WATCH) {
            postedTotal += runRecallWatchScan(context, "2:00 PM Recall Watch Check")
        } else if (slotLabel == "Periodic Android Background Scan") {
            postedTotal += maybeRunCatchUpRecallWatchScan(context)
        }
        return postedTotal
    }

    fun extractVehicleModelLabel(make: String, model: String, title: String): String {
        val cleanMake = make.trim()
        val cleanModel = model.trim()
        if (cleanMake.isNotEmpty() && cleanModel.isNotEmpty()) {
            return if (cleanModel.lowercase(Locale.US).startsWith(cleanMake.lowercase(Locale.US))) {
                cleanModel
            } else {
                "$cleanMake $cleanModel"
            }
        }
        if (cleanModel.isNotEmpty()) return cleanModel
        val cleanTitle = title.trim()
        if (cleanTitle.isNotEmpty()) {
            val stripped = cleanTitle
                .replaceFirst(
                    Regex("^(?:new|used|pre-owned|certified(?:\\s+pre-owned)?|cpo)\\s+", RegexOption.IGNORE_CASE),
                    ""
                )
                .replaceFirst(Regex("^\\d{4}\\s+"), "")
                .trim()
            if (stripped.isNotEmpty()) return stripped
            return cleanTitle
        }
        if (cleanMake.isNotEmpty()) return cleanMake
        return "Vehicle"
    }

    private fun normalizeVehicleType(raw: String): String {
        val s = raw.trim().lowercase(Locale.US)
        if (s.isEmpty() || s == "any" || s == "all" || s == "any type" || s == "any vehicle type") {
            return "Any"
        }
        if (Regex("^(?:car|cars|sedan|sedans|coupe|coupes|hatchback|hatchbacks|convertible|convertibles|wagon|wagons|sportback|fastback|roadster|passenger\\s+car|sports\\s+car)$").matches(s)) {
            return "Car"
        }
        if (Regex("^(?:suv|suvs|cuv|cuvs|crossover|crossovers|sport\\s+utility(?:\\s+vehicle)?)$").matches(s)) {
            return "SUV"
        }
        if (Regex("^(?:truck|trucks|pickup|pickups|pick[\\s-]*up|pickup\\s+trucks?)$").matches(s)) {
            return "Truck"
        }
        if (Regex("^(?:van|vans|minivan|minivans|mini[\\s-]*vans?|cargo\\s+vans?|passenger\\s+vans?|work\\s+vans?|commercial\\s+vans?)$").matches(s)) {
            return "Van"
        }
        return "Any"
    }

    private fun vehicleTypeToBodyTypeFacet(rawType: String): String =
        when (normalizeVehicleType(rawType)) {
            "Car" -> "Sedan,Coupe,Hatchback,Convertible"
            "SUV" -> "SUV,Crossover"
            "Truck" -> "Truck - Crew Cab,Truck - Extended Cab,Truck - Regular Cab"
            "Van" -> "Van,Minivan,Cargo Van"
            else -> ""
        }

    private val VAN_MODEL_REGEX = Regex(
        "\\b(?:e[\\s-]*transit|transit(?:\\s+connect|\\s+cargo|\\s+crew|\\s+passenger|\\s+wagon)?|econoline|e[\\s-]*150|e[\\s-]*250|e[\\s-]*350|e[\\s-]*450|windstar|freestar|aerostar|savana|express|astro|uplander|venture|odyssey|sienna|pacifica|voyager|town\\s*(?:&|and)\\s*country|grand\\s+caravan|caravan|carnival|sedona|sprinter|metris|promaster(?:\\s+city)?|nv\\s*1500|nv\\s*2500|nv\\s*3500|nv200|quest|id\\.?\\s*buzz)\\b",
        RegexOption.IGNORE_CASE
    )

    private val TRUCK_MODEL_REGEX = Regex(
        "\\b(?:f[\\s-]*150|f[\\s-]*250|f[\\s-]*350|f[\\s-]*450|f[\\s-]*550|f[\\s-]*600|f[\\s-]*650|f[\\s-]*750|super\\s*duty|maverick|ranger|sport\\s+trac|silverado|colorado|avalanche|s[\\s-]*10|sierra|canyon|hummer\\s+ev\\s+pickup|ram\\s*(?:1500|2500|3500|4500|5500|pickup|trx|rho)|dakota|gladiator|santa\\s+cruz|tacoma|tundra|frontier|titan|ridgeline|cybertruck|r1t|b[\\s-]*2300|b[\\s-]*3000|b[\\s-]*4000)\\b",
        RegexOption.IGNORE_CASE
    )

    private val SUV_MODEL_REGEX = Regex(
        "\\b(?:mach[\\s-]*e|corolla\\s+cross|ecosport|escape|bronco(?:\\s+sport)?|edge|explorer|expedition|flex|freestyle|excursion|corsair|nautilus|aviator|navigator|mkc|mkx|mkt|trax|trailblazer|equinox|blazer|traverse|tahoe|suburban|captiva|tracker|encore(?:\\s+gx)?|envista|envision|enclave|terranza|terrain|acadia|yukon|hummer\\s+ev\\s+suv|venue|kona|tucson|santa\\s+fe|palisade|ioniq\\s*[59]|nexo|cx[\\s-]*3|cx[\\s-]*30|cx[\\s-]*5|cx[\\s-]*50|cx[\\s-]*7|cx[\\s-]*70|cx[\\s-]*9|cx[\\s-]*90|mx[\\s-]*30|tribute|kicks|rogue(?:\\s+sport)?|murano|pathfinder|armada|ariya|xterra|juke|wrangler|cherokee|grand\\s+cherokee|compass|renegade|patriot|liberty|commander|wagoneer|grand\\s+wagoneer|durango|hornet|journey|nitro|rav4|highlander|grand\\s+highlander|4runner|sequoia|venza|land\\s+cruiser|bz4x|c[\\s-]*hr|fj\\s+cruiser|hr[\\s-]*v|cr[\\s-]*v|passport|pilot|prologue|crosstour|element|soul|seltos|sportage|sorento|telluride|niro|ev6|ev9|crosstrek|forester|outback|ascent|solterra|taos|tiguan|atlas(?:\\s+cross\\s+sport)?|id\\.?\\s*4|gv60|gv70|gv80|xt4|xt5|xt6|escalade|lyriq|optiq|vistiq|rdx|mdx|zdx|adx|ux\\s*\\d*|nx\\s*\\d*|rx\\s*\\d*|gx\\s*\\d*|tx\\s*\\d*|lx\\s*\\d*|rz\\s*\\d*|qx30|qx50|qx55|qx60|qx80|x1|x2|x3|x4|x5|x6|x7|ix|gla|glb|glc|gle|gls|eqb|eqe\\s+suv|eqs\\s+suv|g[\\s-]*550|g[\\s-]*63|q3|q4|q5|q7|q8|sq5|sq7|sq8|xc40|xc60|xc90|ex30|ex90|macan|cayenne|range\\s+rover|defender|discovery|velar|evoque|f[\\s-]*pace|e[\\s-]*pace|i[\\s-]*pace|r1s|model\\s+[xy])\\b",
        RegexOption.IGNORE_CASE
    )

    private val CAR_MODEL_REGEX = Regex(
        "\\b(?:mustang|fusion|focus|fiesta|taurus|crown\\s+victoria|five\\s+hundred|ford\\s+gt|mkz|continental|town\\s+car|zephyr|malibu|impala|camaro|corvette|cruze|sonic|spark|bolt\\s+ev|volt|cobalt|aveo|monte\\s+carlo|cavalier|elantra|sonata|accent|veloster|ioniq\\s*6|azera|genesis\\s+coupe|tiburon|mazda\\s*3|mazda3|mazda\\s*6|mazda6|mazda\\s*2|mazda2|mx[\\s-]*5|miata|rx[\\s-]*8|versa|sentra|altima|maxima|leaf|350z|370z|gt[\\s-]*r|charger|challenger|chrysler\\s+300|dart|avenger|caliber|neon|viper|chrysler\\s+200|sebring|pt\\s+cruiser|corolla|camry|prius|crown|avalon|yaris|gr86|supra|mirai|celica|solara|civic|accord|insight|fit|prelude|s2000|cr[\\s-]*z|forte|k4|k5|optima|rio|stinger|cadenza|k900|impreza|legacy|wrx|brz|jetta|passat|golf|gti|arteon|beetle|cc|eos|g70|g80|g90|ct4|ct5|ct6|ats|cts|xts|integra|tlx|ilx|tsx|rsx|is\\s*\\d+|es\\s*\\d+|gs\\s*\\d+|ls\\s*\\d+|rc\\s*\\d+|lc\\s*\\d+|q50|q60|g35|g37|model\\s+[3s]|taycan|panamera|911|718|boxster|cayman)\\b",
        RegexOption.IGNORE_CASE
    )

    private fun classifyVehicleType(v: JSONObject): String {
        val bodyRaw = "${v.optString("bodyType", "")} ${v.optString("bodyStyle", "")}".trim()
        val modelText = "${v.optString("make", "")} ${v.optString("model", "")} ${v.optString("title", "")} ${v.optString("trim", "")}".trim()

        if (Regex("\\b(?:minivan|mini[\\s-]*van|cargo\\s+van|passenger\\s+van|work\\s+van|van)\\b", RegexOption.IGNORE_CASE).containsMatchIn(bodyRaw)) {
            return "Van"
        }
        if (Regex("\\b(?:truck|pickup|pick[\\s-]*up|crew\\s+cab|super\\s*crew|super\\s*cab|regular\\s+cab|extended\\s+cab|double\\s+cab|quad\\s+cab|mega\\s+cab|king\\s+cab|chassis\\s+cab|cutaway)\\b", RegexOption.IGNORE_CASE).containsMatchIn(bodyRaw)) {
            return "Truck"
        }
        if (Regex("\\b(?:suv|sport\\s+utility|crossover|cuv)\\b", RegexOption.IGNORE_CASE).containsMatchIn(bodyRaw)) {
            return "SUV"
        }
        if (Regex("\\b(?:sedan|coupe|hatchback|convertible|cabriolet|roadster|fastback|sportback|liftback|notchback|hardtop|saloon|passenger\\s+car)\\b", RegexOption.IGNORE_CASE).containsMatchIn(bodyRaw)) {
            return "Car"
        }

        if (v.optString("bedLength", "").trim().isNotEmpty() || v.optString("cabStyle", "").trim().isNotEmpty()) {
            return "Truck"
        }

        if (VAN_MODEL_REGEX.containsMatchIn(modelText)) return "Van"
        if (TRUCK_MODEL_REGEX.containsMatchIn(modelText)) return "Truck"
        if (SUV_MODEL_REGEX.containsMatchIn(modelText)) return "SUV"
        if (CAR_MODEL_REGEX.containsMatchIn(modelText)) return "Car"

        val fullText = "$modelText $bodyRaw"
        if (Regex("\\b(?:cargo\\s+van|passenger\\s+van|minivan)\\b", RegexOption.IGNORE_CASE).containsMatchIn(fullText)) return "Van"
        if (Regex("\\b(?:pickup|crew\\s+cab|supercrew|supercab|regular\\s+cab)\\b", RegexOption.IGNORE_CASE).containsMatchIn(fullText)) return "Truck"
        if (Regex("\\b(?:sport\\s+utility|crossover|\\bsuv\\b)\\b", RegexOption.IGNORE_CASE).containsMatchIn(fullText)) return "SUV"
        if (Regex("\\b(?:sedan|coupe|hatchback|convertible|wagon)\\b", RegexOption.IGNORE_CASE).containsMatchIn(fullText)) return "Car"
        return ""
    }

    private fun formatSpecificVinOrStockLabel(raw: String): String {
        val clean = raw.trim().uppercase(Locale.US)
        if (clean.isEmpty()) return ""
        val alnum = clean.replace(Regex("[^A-Z0-9]"), "")
        val isFullVin = alnum.length == 17 &&
            Regex("^[A-HJ-NPR-Z0-9]{17}$").matches(alnum) &&
            Regex("[A-Z]").containsMatchIn(alnum) &&
            Regex("[0-9]").containsMatchIn(alnum)
        return if (isFullVin) "VIN $alnum" else "Stock #$clean"
    }

    private fun buildTargetLabel(target: JSONObject): String {
        val specificRaw = target.optString("specificVinOrStock", "").trim()
        val specificLabel = formatSpecificVinOrStockLabel(specificRaw)
        val parts = mutableListOf<String>()
        val cond = target.optString("condition", "Any").trim()
        if (cond.isNotEmpty() && !cond.equals("Any", ignoreCase = true)) parts.add(cond)
        val make = target.optString("make", "").trim()
        val model = target.optString("model", "").trim()
        val trim = target.optString("trim", "").trim()
        val vehicleType = normalizeVehicleType(target.optString("vehicleType", "Any"))
        if (make.isNotEmpty()) parts.add(make)
        if (model.isNotEmpty()) parts.add(model)
        if (model.isEmpty() && vehicleType != "Any") parts.add(vehicleType)
        if (trim.isNotEmpty()) parts.add(trim)
        val qualifiers = mutableListOf<String>()
        if (model.isNotEmpty() && vehicleType != "Any") qualifiers.add(vehicleType)
        val doors = target.optString("doors", "").trim()
        val cab = target.optString("cabStyle", "").trim()
        val bed = target.optString("bedLength", "").trim()
        if (doors.isNotEmpty()) qualifiers.add("$doors Doors")
        if (cab.isNotEmpty()) qualifiers.add(cab)
        if (bed.isNotEmpty()) qualifiers.add("${bed.removeSuffix("'")} ft Bed")
        if (specificLabel.isNotEmpty() && (parts.isNotEmpty() || qualifiers.isNotEmpty())) {
            qualifiers.add(specificLabel)
        }
        val base = parts.joinToString(" ")
        return when {
            base.isEmpty() && qualifiers.isEmpty() -> if (specificLabel.isNotEmpty()) specificLabel else "Target Vehicle"
            qualifiers.isEmpty() -> base
            base.isEmpty() -> qualifiers.joinToString(" • ")
            else -> "$base • ${qualifiers.joinToString(" • ")}"
        }
    }

    private fun extractVehicleDoors(
        vin: String,
        modelCode: String,
        title: String,
        model: String,
        trim: String,
        bodyStyle: String,
        bodyType: String,
        cabStyle: String,
        lengthInches: Double,
        commentsClean: String
    ): String {
        val bodyCombined = "$bodyStyle $bodyType $title $trim"
        val explicitBody = Regex("\\b([2345])[-\\s]*(?:doors?|dr\\.?)\\b", RegexOption.IGNORE_CASE)
            .find(bodyCombined)
        if (explicitBody != null) return explicitBody.groupValues[1]

        val modelTitleLower = "$model $title".lowercase(Locale.US)
        val isFullBronco = Regex("\\bbronco\\b").containsMatchIn(modelTitleLower) &&
            !Regex("\\bbronco\\s+sport\\b").containsMatchIn(modelTitleLower)
        if (isFullBronco) {
            val code = modelCode.uppercase(Locale.US).ifEmpty {
                if (vin.length >= 7 && vin.startsWith("1FM", ignoreCase = true)) {
                    vin.substring(4, 7).uppercase(Locale.US)
                } else ""
            }
            if (Regex("^E\\d[AC]$").matches(code)) return "2"
            if (Regex("^E\\d[BDEJ]$").matches(code)) return "4"
            if (lengthInches >= 165.0 && lengthInches < 181.0) return "2"
            if (lengthInches >= 184.0) return "4"
        }

        if (Regex("\\bwrangler\\b").containsMatchIn(modelTitleLower)) {
            if (Regex("\\b(?:unlimited|4xe|rubicon\\s+392)\\b", RegexOption.IGNORE_CASE)
                    .containsMatchIn("$title $trim $commentsClean") || lengthInches >= 183.0
            ) return "4"
            if (lengthInches >= 155.0 && lengthInches < 176.0) return "2"
        }

        if (commentsClean.isNotEmpty()) {
            val scrubbed = commentsClean.replace(
                Regex("\\b\\d[-\\s]*door\\s+intelligent\\s+access\\b|\\b(?:garage|barn|roll[\\s-]*up|rear|cargo|sliding)\\s+doors?\\b", RegexOption.IGNORE_CASE),
                " "
            )
            val m = Regex("\\b([2345])[-\\s]*(?:doors?|dr\\.?)\\b", RegexOption.IGNORE_CASE).find(scrubbed)
            if (m != null) return m.groupValues[1]
        }

        if (cabStyle == "Regular Cab" || Regex("^1FT[MN]F1", RegexOption.IGNORE_CASE).containsMatchIn(vin)) {
            return "2"
        }
        if (cabStyle == "Crew Cab" || cabStyle == "SuperCab") {
            return "4"
        }
        if (Regex("\\b(?:coupe|convertible|roadster)\\b", RegexOption.IGNORE_CASE).containsMatchIn(bodyCombined) &&
            !Regex("\\b(?:gran\\s+coupe|4[-\\s]*door\\s+coupe|sportback)\\b", RegexOption.IGNORE_CASE).containsMatchIn(bodyCombined)
        ) {
            return "2"
        }
        if ((Regex("\\bmustang\\b").containsMatchIn(modelTitleLower) && !Regex("\\bmach[\\s-]*e\\b").containsMatchIn(modelTitleLower)) ||
            Regex("\\b(?:corvette|camaro|challenger|miata|mx[\\s-]*5|brz|gr86|supra)\\b").containsMatchIn(modelTitleLower)
        ) {
            return "2"
        }
        if (Regex("\\bveloster\\b").containsMatchIn(modelTitleLower)) return "3"
        if (Regex("\\b(?:sedan|sport\\s+utility|suv|utility|wagon|minivan|passenger\\s+van|hatchback|crossover)\\b", RegexOption.IGNORE_CASE)
                .containsMatchIn("$bodyStyle $bodyType") && !isFullBronco && !Regex("\\bwrangler\\b").containsMatchIn(modelTitleLower)
        ) {
            return "4"
        }
        return ""
    }

    private fun bedLengthToFacetValues(bedLength: String): List<String> =
        when (bedLength.trim().removeSuffix("'")) {
            "5" -> listOf("5-ft bed")
            "5.5" -> listOf("5-1/2' Box", "5.5-Ft.")
            "6" -> listOf("6-ft bed")
            "6.5" -> listOf("6-1/2' Box")
            "6.75" -> listOf("6 3/4' Box")
            "8" -> listOf("8' Box")
            else -> emptyList()
        }

    private fun expandModelVariants(make: String, model: String): List<String> {
        val m = model.trim()
        if (m.isEmpty()) return emptyList()
        val out = LinkedHashSet<String>()
        out.add(m)
        val sd = Regex("^f[\\s-]*([2345]50)$", RegexOption.IGNORE_CASE).matchEntire(m)
        if (sd != null) {
            val num = sd.groupValues[1]
            out.add("F-$num")
            out.add("Super Duty F-$num")
            out.add("Super Duty F-$num SRW")
            out.add("Super Duty F-$num DRW")
            out.add("F-$num Super Duty")
        } else if (Regex("^f[\\s-]*150$", RegexOption.IGNORE_CASE).matches(m)) {
            out.add("F-150")
        } else if (Regex("^cx[\\s-]*(\\d+)$", RegexOption.IGNORE_CASE).matches(m)) {
            val num = Regex("\\d+").find(m)?.value ?: ""
            out.add("CX-$num")
            out.add("Mazda CX-$num")
        } else if (make.equals("Ram", ignoreCase = true) && Regex("^(1500|2500|3500)$").matches(m)) {
            out.add("Ram $m")
        }
        return out.toList()
    }

    private fun inferMakeFromModel(rawMake: String, rawModel: String): String {
        val cleanMake = rawMake.trim()
        if (cleanMake.isNotEmpty()) return cleanMake
        val m = rawModel.trim()
        if (Regex("^(?:f[\\s-]*\\d{3}|bronco(?:\\s+sport)?|mustang(?:\\s+mach-?e)?|explorer|escape|expedition(?:\\s+max)?|maverick|ranger|transit)$", RegexOption.IGNORE_CASE).matches(m)) {
            return "Ford"
        }
        return ""
    }

    private fun verifyVinsOnWebsite(vins: List<String>): Pair<Boolean, Map<String, JSONObject>> {
        val unique = vins
            .map { it.trim().uppercase(Locale.US).replace(Regex("[^A-Z0-9]"), "") }
            .filter { it.length >= 8 }
            .distinct()
        if (unique.isEmpty()) return Pair(true, emptyMap())
        val liveByVin = LinkedHashMap<String, JSONObject>()
        val chunkSize = 50
        var idx = 0
        while (idx < unique.size) {
            val end = (idx + chunkSize).coerceAtMost(unique.size)
            val vinParam = unique.subList(idx, end).joinToString(",")
            val newRes = querySinglePage(1446609, mapOf("Vin" to vinParam), 1)
            val usedRes = querySinglePage(1446611, mapOf("Vin" to vinParam), 1)
            if (!newRes.third || !usedRes.third) {
                return Pair(false, emptyMap())
            }
            for (v in newRes.first + usedRes.first) {
                val cv = v.optString("vin", "").trim().uppercase(Locale.US)
                if (cv.isNotEmpty()) liveByVin[cv] = v
            }
            idx += chunkSize
        }
        return Pair(true, liveByVin)
    }

    private fun fetchCandidatesForTarget(target: JSONObject): Pair<List<JSONObject>, Boolean> {
        val cond = target.optString("condition", "Any").lowercase(Locale.US)
        val pageIds = when {
            cond == "new" -> listOf(1446609)
            cond == "pre-owned" || cond == "used" || cond == "cpo" || cond == "certified pre-owned" ->
                listOf(1446611)
            else -> listOf(1446609, 1446611)
        }
        val specificVinOrStock = target.optString("specificVinOrStock", "").trim()
        if (specificVinOrStock.isNotEmpty()) {
            val cleanQuery = specificVinOrStock.replace(Regex("\\s+"), "").uppercase(Locale.US)
            val cleanAlnum = cleanQuery.replace(Regex("[^A-Z0-9]"), "")
            val byVinSpecific = LinkedHashMap<String, JSONObject>()
            var okSpecific = false
            val paramSets = mutableListOf<Map<String, String>>()
            if (cleanAlnum.length == 17) {
                paramSets.add(mapOf("Vin" to cleanAlnum))
            }
            paramSets.add(mapOf("Stock" to cleanQuery))
            paramSets.add(mapOf("q" to cleanQuery))
            for (pid in pageIds) {
                for (pset in paramSets) {
                    val res = querySinglePage(pid, pset, 1)
                    if (res.third) okSpecific = true
                    for (v in res.first) {
                        val vin = v.optString("vin", "")
                        if (vin.isNotEmpty() && !byVinSpecific.containsKey(vin)) {
                            byVinSpecific[vin] = v
                        }
                    }
                }
            }
            return Pair(byVinSpecific.values.toList(), okSpecific)
        }
        val model = target.optString("model", "").trim()
        val make = inferMakeFromModel(target.optString("make", ""), model)
        val bedLength = target.optString("bedLength", "").trim()
        val vehicleType = normalizeVehicleType(target.optString("vehicleType", "Any"))
        val bodyTypeQuery = vehicleTypeToBodyTypeFacet(vehicleType)
        val variants = expandModelVariants(make, model)
        val bedFacets = bedLengthToFacetValues(bedLength)
        val byVin = LinkedHashMap<String, JSONObject>()
        var fetchSucceeded = false

        for (pid in pageIds) {
            if (bedFacets.isNotEmpty()) {
                val modelsToQuery = if (variants.isNotEmpty()) variants else listOf("")
                for (mv in modelsToQuery) {
                    for (bf in bedFacets) {
                        val fp = LinkedHashMap<String, String>()
                        fp["BedLength"] = bf
                        if (make.isNotEmpty()) fp["Make"] = make
                        if (mv.isNotEmpty()) fp["Model"] = mv
                        var totalPages = 1
                        var page = 1
                        while (page <= totalPages && page <= 12) {
                            val res = querySinglePage(pid, fp, page, facetBedLength = bedLength)
                            if (res.third) fetchSucceeded = true
                            totalPages = res.second
                            for (v in res.first) {
                                val vin = v.optString("vin", "")
                                if (vin.isNotEmpty()) byVin[vin] = v
                            }
                            page++
                        }
                    }
                }
            }

            if (bodyTypeQuery.isNotEmpty() && model.isEmpty()) {
                val btParams = LinkedHashMap<String, String>()
                btParams["BodyType"] = bodyTypeQuery
                if (make.isNotEmpty()) btParams["Make"] = make
                var totalPages = 1
                var page = 1
                while (page <= totalPages && page <= 15) {
                    val res = querySinglePage(pid, btParams, page)
                    if (res.third) fetchSucceeded = true
                    totalPages = res.second
                    for (v in res.first) {
                        val vin = v.optString("vin", "")
                        if (vin.isNotEmpty() && !byVin.containsKey(vin)) {
                            byVin[vin] = v
                        }
                    }
                    page++
                }
            }

            val skipBroadUnfiltered = bodyTypeQuery.isNotEmpty() && make.isEmpty() && model.isEmpty() && byVin.isNotEmpty()
            if (!skipBroadUnfiltered) {
                val modelRuns = if (make.isNotEmpty() && variants.isNotEmpty()) variants else listOf("")
                for (mv in modelRuns) {
                    val params = LinkedHashMap<String, String>()
                    if (make.isNotEmpty()) params["Make"] = make
                    if (make.isNotEmpty() && mv.isNotEmpty()) params["Model"] = mv

                    var totalPages = 1
                    var page = 1
                    while (page <= totalPages && page <= 12) {
                        val res = querySinglePage(pid, params, page)
                        if (res.third) fetchSucceeded = true
                        totalPages = res.second
                        for (v in res.first) {
                            val vin = v.optString("vin", "")
                            if (vin.isNotEmpty() && !byVin.containsKey(vin)) {
                                byVin[vin] = v
                            }
                        }
                        page++
                    }
                }
            }
        }
        return Pair(byVin.values.toList(), fetchSucceeded)
    }

    private fun querySinglePage(
        pageId: Int,
        params: Map<String, String>,
        pageNumber: Int,
        facetBedLength: String = ""
    ): Triple<List<JSONObject>, Int, Boolean> {
        val qp = LinkedHashMap<String, String>(params)
        qp["pn"] = "96"
        qp["host"] = "www.prestonmotor.com"
        if (pageNumber > 1) qp["pt"] = pageNumber.toString()

        val queryString = qp.entries.joinToString("&") { (k, v) ->
            val encodedVal = URLEncoder.encode(v, "UTF-8")
            val finalVal = if (k == "Vin" || k == "BodyType") {
                encodedVal.replace("%2C", ",", ignoreCase = true)
            } else {
                encodedVal
            }
            "${URLEncoder.encode(k, "UTF-8")}=$finalVal"
        }
        val urlStr =
            "$PRESTON_BASE/api/vhcliaa/vehicle-pages/cosmos/srp/vehicles/19398/$pageId?$queryString"

        var conn: HttpURLConnection? = null
        return try {
            conn = (URL(urlStr).openConnection() as HttpURLConnection).apply {
                requestMethod = "GET"
                connectTimeout = 15_000
                readTimeout = 15_000
                setRequestProperty(
                    "User-Agent",
                    "Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36"
                )
                setRequestProperty("Accept", "application/json")
            }
            if (conn.responseCode != 200) {
                return Triple(emptyList(), 1, false)
            }
            val body = conn.inputStream.bufferedReader().use { it.readText() }
            val data = JSONObject(body)
            val cards = data.optJSONArray("DisplayCards") ?: JSONArray()
            val out = mutableListOf<JSONObject>()
            for (i in 0 until cards.length()) {
                val card = cards.optJSONObject(i) ?: continue
                if (card.optBoolean("IsAdCard", false)) continue
                val vc = card.optJSONObject("VehicleCard") ?: continue
                parseVehicleCard(vc, facetBedLength = facetBedLength)?.let { out.add(it) }
            }
            val paging = data.optJSONObject("Paging")?.optJSONObject("PaginationDataModel")
            val totalCount = paging?.optInt("TotalCount", out.size) ?: out.size
            val pageSize = (paging?.optInt("PageSize", 96) ?: 96).coerceAtLeast(1)
            val calcPages = (totalCount + pageSize - 1) / pageSize
            val totalPages = (paging?.optInt("TotalPages", calcPages) ?: calcPages).coerceIn(1, 15)
            Triple(out, totalPages, true)
        } catch (_: Exception) {
            Triple(emptyList(), 1, false)
        } finally {
            conn?.disconnect()
        }
    }

    private fun extractCabStyle(text: String): String = when {
        Regex("\\b(?:super\\s*crew|crew\\s*cab|crewcab|crewmax)\\b", RegexOption.IGNORE_CASE).containsMatchIn(text) -> "Crew Cab"
        Regex("\\b(?:super\\s*cab|extended\\s*cab|ext\\.?\\s*cab|double\\s*cab|quad\\s*cab)\\b", RegexOption.IGNORE_CASE).containsMatchIn(text) -> "SuperCab"
        Regex("\\b(?:regular\\s*cab|reg\\.?\\s*cab|single\\s*cab|standard\\s*cab)\\b", RegexOption.IGNORE_CASE).containsMatchIn(text) -> "Regular Cab"
        else -> ""
    }

    private fun extractBedLengthFromVehicleText(
        title: String,
        model: String,
        bodyStyle: String,
        commentsClean: String,
        lengthInches: Double,
        facetBedLength: String
    ): String {
        if (facetBedLength.isNotEmpty()) return facetBedLength
        val text = "$title | $bodyStyle | $commentsClean"
        if (Regex("\\b(?:6\\.75|6[\\s-]*3/4)\\s*(?:-|\\s)*(?:ft\\.?|foot|feet|')\\s*(?:pickup\\s*)?(?:bed|box)\\b", RegexOption.IGNORE_CASE).containsMatchIn(text)) {
            return "6.75'"
        }
        if (Regex("\\b(?:6\\.5|6[\\s-]*1/2)\\s*(?:-|\\s)*(?:ft\\.?|foot|feet|')\\s*(?:styleside\\s+|pickup\\s+)?(?:bed|box)\\b", RegexOption.IGNORE_CASE).containsMatchIn(text)) {
            return "6.5'"
        }
        if (Regex("\\b(?:5\\.5|5[\\s-]*1/2)\\s*(?:-|\\s)*(?:ft\\.?|foot|feet|')\\s*(?:styleside\\s+|pickup\\s+)?(?:bed|box)\\b", RegexOption.IGNORE_CASE).containsMatchIn(text)) {
            return "5.5'"
        }
        if (Regex("\\b8(?:\\.0)?\\s*(?:-|\\s)*(?:ft\\.?|foot|feet|')\\s*(?:styleside\\s+|pickup\\s+)?(?:bed|box)\\b", RegexOption.IGNORE_CASE).containsMatchIn(text)) {
            return "8'"
        }
        if (Regex("\\b5(?:\\.0)?\\s*(?:-|\\s)*(?:ft\\.?|foot|feet|')\\s*(?:pickup\\s*)?(?:bed|box)\\b", RegexOption.IGNORE_CASE).containsMatchIn(text)) {
            return "5'"
        }
        if (Regex("\\b6(?:\\.0)?\\s*(?:-|\\s)*(?:ft\\.?|foot|feet|')\\s*(?:pickup\\s*)?(?:bed|box)\\b", RegexOption.IGNORE_CASE).containsMatchIn(text)) {
            return "6'"
        }
        val isF150 = Regex("\\bf[\\s+-]*150\\b", RegexOption.IGNORE_CASE).containsMatchIn("$model $title") &&
            !title.contains("lightning", ignoreCase = true)
        if (isF150 && lengthInches > 0.0) {
            val cab = extractCabStyle("$bodyStyle $title $commentsClean")
            if (cab == "Regular Cab") {
                if (lengthInches in 207.0..212.0) return "6.5'"
                if (lengthInches in 225.0..230.0) return "8'"
            } else if (cab == "SuperCab") {
                if (lengthInches in 229.0..235.0) return "6.5'"
                if (lengthInches in 248.0..253.0) return "8'"
            }
        }
        return ""
    }

    private fun parseVehicleCard(vc: JSONObject, facetBedLength: String = ""): JSONObject? {
        val vin = vc.optString("VehicleVin", "").trim()
        if (vin.isEmpty()) return null

        var finalPrice: Double? = null
        var msrp: Double? = null
        val b64 = vc.optString("VehiclePriceLibrary", "")
        if (b64.isNotEmpty()) {
            try {
                val decoded = String(Base64.decode(b64, Base64.DEFAULT), Charsets.UTF_8)
                val kv = HashMap<String, Double>()
                for (entry in decoded.split(";")) {
                    val idx = entry.indexOf(':')
                    if (idx == -1) continue
                    val k = entry.substring(0, idx).trim()
                    val v = entry.substring(idx + 1).trim().toDoubleOrNull()
                    if (v != null && v > 0.0) kv[k] = v
                }
                msrp = kv["MSRP"] ?: kv["calc_MSRP"]
                finalPrice = kv["calc_FINAL PRICE"]
                    ?: kv["Internet Price"]
                    ?: kv["Selling Price"]
                    ?: kv["calc_INTERNET PRICE"]
                    ?: msrp
            } catch (_: Exception) {
            }
        }

        val vcInternet = vc.optDouble("VehicleInternetPrice", 0.0)
        val vcMsrp = vc.optDouble("VehicleMsrp", 0.0)
        if (finalPrice == null) {
            finalPrice = when {
                vcInternet > 0.0 -> vcInternet
                vcMsrp > 0.0 -> vcMsrp
                else -> null
            }
        }
        if (msrp == null && vcMsrp > 0.0) msrp = vcMsrp

        val highlights = JSONArray()
        val rawHighlights = vc.optJSONObject("VehicleHighlightsModel")?.optJSONArray("Highlights")
        if (rawHighlights != null) {
            for (i in 0 until rawHighlights.length()) {
                highlights.put(rawHighlights.optString(i, ""))
            }
        }

        val commentsClean = vc.optString("VehicleComments", "")
            .replace(Regex("<[^>]+>"), " ")
            .replace(Regex("\\s+"), " ")
            .trim()
        val titleStr = vc.optString("VehicleName", "")
        val modelStr = vc.optString("VehicleModel", "")
        val trimStr = vc.optString("VehicleTrim", vc.optString("VehicleRuleAdjustedTrim", "")).trim()
        val bodyStyle = vc.optString("VehicleBodyStyle", vc.optString("VehicleBodyType", ""))
        val bodyType = vc.optString("VehicleBodyType", "")
        val modelCode = vc.optString("VehicleModelCode", "").trim()
        val lenInches = vc.optDouble("Length", 0.0)
        val bedLength = extractBedLengthFromVehicleText(
            title = titleStr,
            model = modelStr,
            bodyStyle = bodyStyle,
            commentsClean = commentsClean,
            lengthInches = lenInches,
            facetBedLength = facetBedLength
        )
        val cabStyle = extractCabStyle("$bodyStyle $titleStr $commentsClean")
        val doors = extractVehicleDoors(
            vin = vin,
            modelCode = modelCode,
            title = titleStr,
            model = modelStr,
            trim = trimStr,
            bodyStyle = bodyStyle,
            bodyType = bodyType,
            cabStyle = cabStyle,
            lengthInches = lenInches,
            commentsClean = commentsClean
        )

        val city = vc.optString("DealerLocatedAtCity", "").trim()
        val state = vc.optString("DealerLocatedAtState", "").trim()
        val branch = vc.optString(
            "VehicleLocationLabel",
            vc.optString("VehicleLocation", vc.optString("DealerName", "Preston Automotive Group"))
        ).trim()
        val cityState = listOf(city, state).filter { it.isNotEmpty() }.joinToString(", ")
        val location = if (cityState.isEmpty() || branch.contains(city, ignoreCase = true)) {
            branch
        } else {
            "$branch ($cityState)"
        }

        val imgModel = vc.optJSONObject("VehicleImageModel")
        val photoList = imgModel?.optJSONObject("VehicleImageCarouselModel")?.optJSONArray("PhotoList")
        val rawPhoto = if (photoList != null && photoList.length() > 0) {
            photoList.optString(0, "")
        } else {
            imgModel?.optString("VehiclePhotoSrc", "") ?: ""
        }
        val photoUrl = when {
            rawPhoto.isEmpty() -> ""
            rawPhoto.startsWith("http") -> rawPhoto
            else -> "$PRESTON_BASE$rawPhoto"
        }
        val rawDetail = imgModel?.optString("VehicleDetailUrl", PRESTON_BASE) ?: PRESTON_BASE
        val listingUrl = if (rawDetail.startsWith("http")) rawDetail else "$PRESTON_BASE$rawDetail"

        val isCpo = vc.optBoolean("VehicleCpo", false)
        val condition = if (isCpo) {
            "Certified Pre-Owned"
        } else {
            vc.optString("VehicleCondition", if (vc.optString("VehicleType") == "new") "New" else "Pre-Owned")
        }

        val rawDt = "${vc.optString("VehicleDriveTrain", "")} $highlights $commentsClean".uppercase(Locale.US)
        val drivetrain = when {
            rawDt.contains("4X4") || rawDt.contains("FOUR WHEEL DRIVE") || rawDt.contains("4WD") -> "4WD"
            rawDt.contains("ALL WHEEL DRIVE") || rawDt.contains("ALL-WHEEL") || rawDt.contains("AWD") -> "AWD"
            rawDt.contains("FWD") -> "FWD"
            rawDt.contains("RWD") -> "RWD"
            else -> ""
        }

        return JSONObject().apply {
            put("vin", vin)
            put("stockNumber", vc.optString("VehicleStockNumber", ""))
            put("title", titleStr)
            val yr = vc.optInt("VehicleYear", 0)
            if (yr > 0) put("year", yr)
            put("make", vc.optString("VehicleMake", ""))
            put("model", modelStr)
            put("trim", trimStr)
            put("bodyStyle", bodyStyle)
            put("bodyType", bodyType)
            put("doors", doors)
            put("bedLength", bedLength)
            put("cabStyle", cabStyle)
            put("condition", condition)
            if (finalPrice != null && finalPrice > 0.0) put("price", finalPrice)
            if (msrp != null && msrp > 0.0) put("msrp", msrp)
            put("location", location)
            put("mileage", vc.optInt("VehicleMileage", 0))
            put("drivetrain", drivetrain)
            put("engine", vc.optString("VehicleEngine", ""))
            put("exteriorColor", vc.optString("ExteriorColorLabel", ""))
            put("interiorColor", vc.optString("InteriorColorLabel", ""))
            put("photoUrl", photoUrl)
            put("listingUrl", listingUrl)
            put("highlights", highlights)
        }
    }

    private fun matchesTargetCriteria(target: JSONObject, v: JSONObject): Boolean {
        val specificRaw = target.optString("specificVinOrStock", "").trim()
        if (specificRaw.isNotEmpty()) {
            val cleanAlnum = specificRaw.uppercase(Locale.US).replace(Regex("[^A-Z0-9]"), "")
            val vVin = v.optString("vin", "").trim().uppercase(Locale.US).replace(Regex("[^A-Z0-9]"), "")
            val vStock = v.optString("stockNumber", "").trim().uppercase(Locale.US).replace(Regex("[^A-Z0-9]"), "")
            val matchesVinOrStock = (vVin.isNotEmpty() && vVin == cleanAlnum) ||
                (vStock.isNotEmpty() && vStock == cleanAlnum) ||
                (cleanAlnum.length in 6..16 && vVin.length == 17 && vVin.endsWith(cleanAlnum))
            if (!matchesVinOrStock) return false
        }
        val targetVehicleType = normalizeVehicleType(target.optString("vehicleType", "Any"))
        if (targetVehicleType != "Any") {
            val classified = classifyVehicleType(v)
            if (classified.isEmpty() || classified != targetVehicleType) return false
        }
        val make = target.optString("make", "").trim().lowercase(Locale.US)
        if (make.isNotEmpty()) {
            val hay = "${v.optString("make")} ${v.optString("title")}".lowercase(Locale.US)
            if (!hay.contains(make)) return false
        }
        val model = target.optString("model", "").trim()
        if (model.isNotEmpty()) {
            val combinedLower = "${v.optString("model")} ${v.optString("title")}".lowercase(Locale.US)
            val modelLower = model.lowercase(Locale.US)
            if (modelLower == "bronco" && Regex("\\bbronco\\s+sport\\b").containsMatchIn(combinedLower)) return false
            if (modelLower == "mustang" && Regex("\\bmach[\\s-]*e\\b").containsMatchIn(combinedLower)) return false
            if (modelLower == "cherokee" && Regex("\\bgrand\\s+cherokee\\b").containsMatchIn(combinedLower)) return false
            if (Regex("^f[\\s-]*150$", RegexOption.IGNORE_CASE).matches(model) && combinedLower.contains("lightning")) return false

            val fMatch = Regex("^f[\\s-]*(\\d{3})$", RegexOption.IGNORE_CASE).matchEntire(model)
            if (fMatch != null) {
                val num = fMatch.groupValues[1]
                if (!Regex("\\bf[\\s+-]*$num\\b").containsMatchIn(combinedLower)) return false
            } else {
                val tokens = modelLower.replace("-", " ").split(Regex("\\s+")).filter { it.isNotEmpty() }
                val hay = combinedLower.replace("-", " ").replace("+", " ")
                if (!tokens.all { tok -> Regex("\\b${Regex.escape(tok)}\\b").containsMatchIn(hay) }) return false
            }
        }
        val trim = target.optString("trim", "").replace("®", "").replace("™", "").trim()
        if (trim.isNotEmpty()) {
            val vTrim = v.optString("trim", "").replace("®", "").replace("™", "").trim()
            val vTitle = v.optString("title", "").replace("®", "").replace("™", "").trim()
            val escaped = Regex.escape(trim).replace(Regex("[\\s\\\\-]+"), "[\\\\s-]+")
            val trimRegex = Regex("\\b$escaped\\b(?![-\\w])", RegexOption.IGNORE_CASE)
            if (!trimRegex.containsMatchIn(vTrim) && !trimRegex.containsMatchIn(vTitle)) {
                return false
            }
        }
        val targetDoors = Regex("\\b([2345])\\b").find(target.optString("doors", ""))?.groupValues?.get(1) ?: ""
        if (targetDoors.isNotEmpty()) {
            val vDoors = v.optString("doors", "").trim()
            if (vDoors != targetDoors) return false
        }
        val targetBed = target.optString("bedLength", "").trim().removeSuffix("'")
        if (targetBed.isNotEmpty()) {
            if (v.optString("bedLength", "").trim().removeSuffix("'") != targetBed) return false
        }
        val targetCab = target.optString("cabStyle", "").trim()
        if (targetCab.isNotEmpty()) {
            if (v.optString("cabStyle", "").trim() != targetCab) return false
        }
        val cond = target.optString("condition", "Any").trim().lowercase(Locale.US)
        if (cond.isNotEmpty() && cond != "any") {
            val vc = v.optString("condition", "").lowercase(Locale.US)
            if (cond == "new" && !vc.contains("new")) return false
            if (cond == "cpo" && !vc.contains("certified")) return false
            if (cond == "pre-owned" && vc.contains("new") && !vc.contains("pre")) return false
        }
        val yr = v.optInt("year", 0)
        val minYear = target.optInt("minYear", 0)
        val maxYear = target.optInt("maxYear", 0)
        if (minYear > 0 && yr > 0 && yr < minYear) return false
        if (maxYear > 0 && yr > 0 && yr > maxYear) return false

        val minPrice = target.optDouble("minPrice", 0.0)
        val maxPrice = target.optDouble("maxPrice", 0.0)
        if (minPrice > 0.0 || maxPrice > 0.0) {
            val pr = v.optDouble("price", 0.0)
            val msrp = v.optDouble("msrp", 0.0)
            val effective = if (pr > 0.0) pr else msrp
            if (effective <= 0.0) return false
            if (minPrice > 0.0 && effective < minPrice) return false
            if (maxPrice > 0.0 && effective > maxPrice) return false
        }

        val maxMileage = target.optInt("maxMileage", 0)
        if (maxMileage > 0) {
            val miles = v.optInt("mileage", 0)
            if (miles > maxMileage) return false
        }

        val dt = target.optString("drivetrain", "Any").trim().uppercase(Locale.US)
        if (dt.isNotEmpty() && dt != "ANY") {
            val vDt = v.optString("drivetrain", "").uppercase(Locale.US)
            val ok = when (dt) {
                "4WD", "AWD", "4WD/AWD" -> vDt.contains("4WD") || vDt.contains("AWD")
                else -> vDt.contains(dt)
            }
            if (!ok) return false
        }

        val rawTargetColor = target.optString("exteriorColor", "").trim()
        if (rawTargetColor.isNotEmpty() && !rawTargetColor.equals("Any", ignoreCase = true)) {
            val wantedColors = rawTargetColor
                .split(Regex("[,;|/]+|\\b(?:or|and)\\b", RegexOption.IGNORE_CASE))
                .map { it.trim().lowercase(Locale.US) }
                .filter { it.isNotEmpty() && it != "any" && it != "any color" }
            if (wantedColors.isNotEmpty()) {
                val vColor = v.optString("exteriorColor", "").lowercase(Locale.US)
                if (vColor.isEmpty()) return false
                val anyColorMatches = wantedColors.any { c ->
                    when (c) {
                        "gray", "grey" -> vColor.contains("gray") || vColor.contains("grey") || vColor.contains("slate") || vColor.contains("magnetic") || vColor.contains("carbonized") || vColor.contains("charcoal")
                        "white" -> vColor.contains("white") || vColor.contains("ivory") || vColor.contains("pearl") || vColor.contains("oxford")
                        "black" -> vColor.contains("black") || vColor.contains("ebony") || vColor.contains("onyx") || vColor.contains("agate")
                        "silver" -> vColor.contains("silver") || vColor.contains("ingot") || vColor.contains("billet")
                        "blue" -> vColor.contains("blue") || vColor.contains("navy") || vColor.contains("azure") || vColor.contains("antimatter") || vColor.contains("velocity")
                        "red" -> vColor.contains("red") || vColor.contains("ruby") || vColor.contains("crimson") || vColor.contains("burgundy")
                        "brown" -> vColor.contains("brown") || vColor.contains("bronze") || vColor.contains("copper") || vColor.contains("mocha") || vColor.contains("kodiak")
                        "tan" -> vColor.contains("tan") || vColor.contains("beige") || vColor.contains("sand") || vColor.contains("dune") || vColor.contains("terrain")
                        else -> vColor.contains(c)
                    }
                }
                if (!anyColorMatches) return false
            }
        }
        return true
    }

    private fun refreshWidgetCounts(
        context: Context,
        guestsArr: JSONArray,
        matchesArr: JSONArray
    ) {
        try {
            val countsByGuest = HashMap<String, Int>()
            for (i in 0 until matchesArr.length()) {
                val m = matchesArr.optJSONObject(i) ?: continue
                val gid = m.optString("guestId", "")
                if (gid.isNotEmpty()) {
                    countsByGuest[gid] = (countsByGuest[gid] ?: 0) + 1
                }
            }
            val guestsList = mutableListOf<JSONObject>()
            for (i in 0 until guestsArr.length()) {
                guestsArr.optJSONObject(i)?.let { guestsList.add(it) }
            }
            guestsList.sortByDescending { it.optString("createdAt", "") }

            val topTen = JSONArray()
            for (g in guestsList.take(10)) {
                val gid = g.optString("id", "")
                topTen.put(
                    JSONObject().apply {
                        put("id", gid)
                        put("name", g.optString("name", ""))
                        put("targetSummary", buildTargetLabel(g))
                        put("matchCount", countsByGuest[gid] ?: 0)
                        put("createdAt", g.optString("createdAt", ""))
                    }
                )
            }
            val prefs = context.getSharedPreferences(MainActivity.PREFS_NAME, Context.MODE_PRIVATE)
            prefs.edit().putString(MainActivity.KEY_RECENT_TEN_JSON, topTen.toString()).apply()

            val appWidgetManager = AppWidgetManager.getInstance(context)
            val component = ComponentName(context, PrestonGuestWidgetProvider::class.java)
            val appWidgetIds = appWidgetManager.getAppWidgetIds(component)
            appWidgetManager.notifyAppWidgetViewDataChanged(appWidgetIds, R.id.widget_guest_list)
            PrestonGuestWidgetProvider.updateAllWidgets(context)
        } catch (_: Exception) {
        }
    }

    private fun maybeRunCatchUpRecallWatchScan(context: Context): Int {
        return try {
            val cal = Calendar.getInstance()
            val mins = cal.get(Calendar.HOUR_OF_DAY) * 60 + cal.get(Calendar.MINUTE)
            val dateKey = String.format(
                Locale.US,
                "%04d-%02d-%02d",
                cal.get(Calendar.YEAR),
                cal.get(Calendar.MONTH) + 1,
                cal.get(Calendar.DAY_OF_MONTH)
            )
            val slotInfo: Pair<String, String> = when {
                mins in (8 * 60 + 30)..(10 * 60) -> Pair("${dateKey}_08:30", "8:30 AM Recall Watch Check")
                mins in (14 * 60)..(15 * 60 + 30) -> Pair("${dateKey}_14:00", "2:00 PM Recall Watch Check")
                else -> return 0
            }

            val storeFile = File(context.filesDir, MainActivity.STORE_FILENAME)
            if (!storeFile.exists()) return 0
            val raw = synchronized(storeLock) { storeFile.readText() }
            if (raw.isBlank()) return 0
            val root = JSONObject(raw)
            val settingsObj = root.optJSONObject("settings") ?: JSONObject()
            val completedArr = settingsObj.optJSONArray("completedRecallWatchSlots") ?: JSONArray()
            for (i in 0 until completedArr.length()) {
                if (completedArr.optString(i, "") == slotInfo.first) {
                    return 0
                }
            }
            runRecallWatchScan(context, slotInfo.second)
        } catch (_: Exception) {
            0
        }
    }

    private data class NativeRecallCampaign(
        val campaignNumber: String,
        val oemRecallNumber: String,
        val applicability: String,
        val completionStatus: String,
        val remedyAvailable: Boolean
    ) {
        val isIncomplete: Boolean
            get() = completionStatus != "complete" &&
                completionStatus != "not_applicable" &&
                !Regex("other\\s+(?:engine|powertrain)", RegexOption.IGNORE_CASE)
                    .containsMatchIn(applicability)

        val isRemedyUnavailable: Boolean
            get() = completionStatus == "incomplete_no_remedy" || !remedyAvailable
    }

    fun runRecallWatchScan(
        context: Context,
        slotLabel: String = "8:30 AM Recall Watch Check"
    ): Int {
        if (!isScanningRecallWatch.compareAndSet(false, true)) return 0
        try {
            val storeFile = File(context.filesDir, MainActivity.STORE_FILENAME)
            if (!storeFile.exists()) return 0
            val rawText = synchronized(storeLock) { storeFile.readText() }
            if (rawText.isBlank()) return 0

            val root = JSONObject(rawText)
            val guestsArr = root.optJSONArray("guests") ?: JSONArray()
            val matchesArr = root.optJSONArray("matches") ?: JSONArray()
            val notifsArr = root.optJSONArray("notifications") ?: JSONArray()
            val calendarEventsArr = root.optJSONArray("calendarEvents") ?: JSONArray()
            val settingsObj = root.optJSONObject("settings") ?: JSONObject()
            val overridesObj = root.optJSONObject("recallStatusOverrides") ?: JSONObject()

            val isoFmt = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss.SSS'Z'", Locale.US).apply {
                timeZone = TimeZone.getTimeZone("UTC")
            }
            val nowDate = Date()
            val nowIso = isoFmt.format(nowDate)

            val cal = Calendar.getInstance()
            val dateKey = String.format(
                Locale.US,
                "%04d-%02d-%02d",
                cal.get(Calendar.YEAR),
                cal.get(Calendar.MONTH) + 1,
                cal.get(Calendar.DAY_OF_MONTH)
            )
            val lowerSlot = slotLabel.lowercase(Locale.US)
            val slotCode = when {
                lowerSlot.contains("8:30") || lowerSlot.contains("08:30") -> "08:30"
                lowerSlot.contains("2:00") || lowerSlot.contains("14:00") -> "14:00"
                else -> ""
            }

            var settingsMutated = false
            if (slotCode.isNotEmpty()) {
                val rwKey = "${dateKey}_$slotCode"
                val existingCompleted = mutableListOf<String>()
                val rawCompleted = settingsObj.optJSONArray("completedRecallWatchSlots")
                if (rawCompleted != null) {
                    for (i in 0 until rawCompleted.length()) {
                        val s = rawCompleted.optString(i, "").trim()
                        if (s.isNotEmpty()) existingCompleted.add(s)
                    }
                }
                if (!existingCompleted.contains(rwKey)) {
                    existingCompleted.add(rwKey)
                    val trimmed = if (existingCompleted.size > 40) {
                        existingCompleted.subList(existingCompleted.size - 40, existingCompleted.size)
                    } else {
                        existingCompleted
                    }
                    val nextCompletedArr = JSONArray()
                    trimmed.forEach { nextCompletedArr.put(it) }
                    settingsObj.put("completedRecallWatchSlots", nextCompletedArr)
                }
            }
            settingsObj.put("lastRecallWatchCheckSlot", slotLabel)
            settingsObj.put("lastRecallWatchCheckedAt", nowIso)
            root.put("settings", settingsObj)
            settingsMutated = true

            val guestsById = HashMap<String, JSONObject>()
            for (i in 0 until guestsArr.length()) {
                val g = guestsArr.optJSONObject(i) ?: continue
                val gid = g.optString("id", "").trim()
                if (gid.isNotEmpty()) guestsById[gid] = g
            }

            val candidates = mutableListOf<JSONObject>()
            for (i in 0 until matchesArr.length()) {
                val m = matchesArr.optJSONObject(i) ?: continue
                val onWatch = m.optBoolean("isOnRecallWatch", false) || m.optInt("isOnRecallWatch", 0) == 1
                if (!onWatch) continue
                if (m.optString("recallWatchFixNotifiedAt", "").trim().isNotEmpty()) continue
                val vin = m.optString("vin", "").trim().uppercase(Locale.US)
                if (!Regex("^[A-HJ-NPR-Z0-9]{17}$").matches(vin)) continue
                candidates.add(m)
            }

            if (candidates.isEmpty()) {
                if (settingsMutated) {
                    synchronized(storeLock) {
                        storeFile.writeText(root.toString())
                    }
                }
                return 0
            }

            val campaignsByVin = HashMap<String, List<NativeRecallCampaign>>()
            val newNotifsToPrepend = mutableListOf<JSONObject>()
            val newCalEventsToPrepend = mutableListOf<JSONObject>()
            var fixesPosted = 0
            val tzId = settingsObj.optString("timezone", "").trim().ifEmpty { TimeZone.getDefault().id }

            for (matchObj in candidates) {
                val vin = matchObj.optString("vin", "").trim().uppercase(Locale.US)
                val gid = matchObj.optString("guestId", "").trim()
                val guestObj = guestsById[gid] ?: continue

                val campaigns = campaignsByVin[vin] ?: fetchNativeVinRecalls(vin, overridesObj)?.also {
                    campaignsByVin[vin] = it
                } ?: continue

                val prevStatus = matchObj.optString("recallWatchStatus", "").trim()
                val isInitialPlacement = prevStatus.isEmpty() || prevStatus == "pending_check"
                val addedAt = matchObj.optString("recallWatchAddedAt", "").trim().ifEmpty { nowIso }
                val prevCampaigns = mutableListOf<String>()
                val prevArr = matchObj.optJSONArray("recallWatchCampaigns")
                if (prevArr != null) {
                    for (ci in 0 until prevArr.length()) {
                        val cid = prevArr.optString(ci, "").trim()
                        if (cid.isNotEmpty()) prevCampaigns.add(cid)
                    }
                }

                val incompleteNow = campaigns.filter { it.isIncomplete }
                val noRemedyNow = incompleteNow.filter { it.isRemedyUnavailable }

                var triggerFixAlert = false
                var badge = ""

                if (noRemedyNow.isNotEmpty()) {
                    badge = formatNativeRecallBadges(noRemedyNow)
                    val trackedArr = JSONArray()
                    incompleteNow.map { it.campaignNumber.trim() }.filter { it.isNotEmpty() }
                        .forEach { trackedArr.put(it) }
                    matchObj.put("isOnRecallWatch", true)
                    matchObj.put("recallWatchAddedAt", addedAt)
                    matchObj.put("recallWatchUpdatedAt", nowIso)
                    matchObj.put("recallWatchStatus", "watching_waiting_for_fix")
                    matchObj.put(
                        "recallWatchSummary",
                        "Active Recall ($badge) — Waiting for Manufacturer Fix • Checked Daily at 8:30 AM & 2:00 PM"
                    )
                    matchObj.put("recallWatchCampaigns", trackedArr)
                    matchObj.put("recallWatchLastCheckedAt", nowIso)
                } else if (incompleteNow.isNotEmpty()) {
                    badge = formatNativeRecallBadges(incompleteNow)
                    val trackedArr = JSONArray()
                    incompleteNow.map { it.campaignNumber.trim() }.filter { it.isNotEmpty() }
                        .forEach { trackedArr.put(it) }
                    matchObj.put("isOnRecallWatch", true)
                    matchObj.put("recallWatchAddedAt", addedAt)
                    matchObj.put("recallWatchUpdatedAt", nowIso)
                    matchObj.put("recallWatchStatus", "fix_available")
                    matchObj.put(
                        "recallWatchSummary",
                        "Recall Fix Available ($badge) — Call Appointment Added to Calendar"
                    )
                    matchObj.put("recallWatchCampaigns", trackedArr)
                    matchObj.put("recallWatchLastCheckedAt", nowIso)
                    matchObj.put("recallWatchFixNotifiedAt", nowIso)
                    triggerFixAlert = true
                } else if (!isInitialPlacement && prevStatus == "watching_waiting_for_fix") {
                    val matchedComplete = campaigns.filter { prevCampaigns.contains(it.campaignNumber.trim()) }
                    badge = if (matchedComplete.isNotEmpty()) {
                        formatNativeRecallBadges(matchedComplete)
                    } else if (prevCampaigns.isNotEmpty()) {
                        prevCampaigns.joinToString(", ")
                    } else {
                        "Recall"
                    }
                    val trackedArr = JSONArray()
                    prevCampaigns.forEach { trackedArr.put(it) }
                    matchObj.put("isOnRecallWatch", true)
                    matchObj.put("recallWatchAddedAt", addedAt)
                    matchObj.put("recallWatchUpdatedAt", nowIso)
                    matchObj.put("recallWatchStatus", "fix_available")
                    matchObj.put(
                        "recallWatchSummary",
                        "Recall Fix Completed ($badge) — Call Appointment Added to Calendar"
                    )
                    matchObj.put("recallWatchCampaigns", trackedArr)
                    matchObj.put("recallWatchLastCheckedAt", nowIso)
                    matchObj.put("recallWatchFixNotifiedAt", nowIso)
                    triggerFixAlert = true
                } else {
                    matchObj.put("isOnRecallWatch", true)
                    matchObj.put("recallWatchAddedAt", addedAt)
                    matchObj.put("recallWatchUpdatedAt", nowIso)
                    matchObj.put("recallWatchStatus", "no_active_recall")
                    matchObj.put(
                        "recallWatchSummary",
                        "No Active Recalls Currently Open — Checked Daily at 8:30 AM & 2:00 PM"
                    )
                    matchObj.put("recallWatchCampaigns", JSONArray())
                    matchObj.put("recallWatchLastCheckedAt", nowIso)
                }

                if (triggerFixAlert) {
                    guestObj.put("updatedAt", nowIso)
                    val guestName = guestObj.optString("name", "Client").trim().ifEmpty { "Client" }
                    val guestPhone = guestObj.optString("phone", "").trim()
                    val makeStr = matchObj.optString("make", "").trim()
                    val modelStr = matchObj.optString("model", "").trim()
                    val titleStr = matchObj.optString("title", "").trim()
                    val locationStr = matchObj.optString("location", "").trim()
                        .ifEmpty { "Preston Automotive Group" }
                    val priceVal = if (matchObj.has("price")) matchObj.optDouble("price") else null
                    val modelLabel = extractVehicleModelLabel(makeStr, modelStr, titleStr)
                    val notifTitle = "$guestName - Recall Fix Available - $modelLabel"
                    val vehDisplay = titleStr.ifEmpty { modelLabel }
                    val badgeSuffix = if (badge.isNotEmpty()) " ($badge)" else ""
                    val subtitle = "Recall fix available for $vehDisplay$badgeSuffix • Call $guestName"
                    val notifId = "notif-recall-fix-$gid-$vin-${System.currentTimeMillis()}"

                    val notifObj = JSONObject().apply {
                        put("id", notifId)
                        put("guestId", gid)
                        put("guestName", guestName)
                        put("guestPhone", guestPhone)
                        put("vin", vin)
                        put("vehicleModel", modelLabel)
                        put("vehicleTitle", titleStr)
                        put("message", notifTitle)
                        put("alertType", "recall_fix_available")
                        put("subtitle", subtitle)
                        put("location", locationStr)
                        if (priceVal != null && priceVal > 0.0) put("price", priceVal)
                        put("createdAt", nowIso)
                        put("read", false)
                    }
                    newNotifsToPrepend.add(notifObj)

                    val calEventObj = createNativeRecallFixCalendarAppointment(
                        context = context,
                        guestId = gid,
                        guestName = guestName,
                        guestPhone = guestPhone,
                        vin = vin,
                        modelLabel = modelLabel,
                        vehicleTitle = titleStr,
                        location = locationStr,
                        recallSummary = matchObj.optString("recallWatchSummary", ""),
                        timeZoneId = tzId,
                        nowIso = nowIso
                    )
                    newCalEventsToPrepend.add(calEventObj)

                    val posted = MatchNotificationHelper.postMatchNotification(
                        context = context,
                        notifId = notifId.hashCode() and 0x7fffffff,
                        guestId = gid,
                        guestName = guestName,
                        guestPhone = guestPhone,
                        vehicleModel = modelLabel,
                        vehicleTitle = titleStr,
                        price = priceVal,
                        location = locationStr,
                        alertType = "recall_fix_available",
                        fallbackTitle = notifTitle,
                        fallbackBody = subtitle
                    )
                    if (posted) fixesPosted++
                }
            }

            if (newNotifsToPrepend.isNotEmpty()) {
                val mergedNotifs = JSONArray()
                newNotifsToPrepend.forEach { mergedNotifs.put(it) }
                for (i in 0 until notifsArr.length()) {
                    notifsArr.optJSONObject(i)?.let { mergedNotifs.put(it) }
                }
                root.put("notifications", mergedNotifs)
            }
            if (newCalEventsToPrepend.isNotEmpty()) {
                val dedupeIds = newCalEventsToPrepend.map { it.optString("id", "") }.toHashSet()
                val mergedCal = JSONArray()
                newCalEventsToPrepend.forEach { mergedCal.put(it) }
                for (i in 0 until calendarEventsArr.length()) {
                    val ev = calendarEventsArr.optJSONObject(i) ?: continue
                    if (!dedupeIds.contains(ev.optString("id", ""))) {
                        mergedCal.put(ev)
                    }
                }
                root.put("calendarEvents", mergedCal)
            }

            synchronized(storeLock) {
                storeFile.writeText(root.toString())
            }
            return fixesPosted
        } catch (_: Exception) {
            return 0
        } finally {
            isScanningRecallWatch.set(false)
        }
    }

    private fun formatNativeRecallBadges(list: List<NativeRecallCampaign>): String {
        return list.take(3).joinToString(", ") { c ->
            when {
                c.campaignNumber.isNotEmpty() && c.oemRecallNumber.isNotEmpty() ->
                    "${c.campaignNumber} / OEM #${c.oemRecallNumber}"
                c.campaignNumber.isNotEmpty() -> c.campaignNumber
                c.oemRecallNumber.isNotEmpty() -> "OEM #${c.oemRecallNumber}"
                else -> "Open Recall"
            }
        }
    }

    private fun isNativeRemedyUnavailableText(vararg texts: String): Boolean {
        val combined = texts.map { it.trim() }.filter { it.isNotEmpty() }.joinToString(" ")
        return Regex(
            "remedy\\s+(?:is\\s+)?not\\s+(?:yet\\s+)?available|remedy\\s+(?:is\\s+)?currently\\s+under\\s+development|remedy\\s+under\\s+development|parts\\s+are\\s+not\\s+(?:yet\\s+)?available",
            RegexOption.IGNORE_CASE
        ).containsMatchIn(combined)
    }

    private fun normalizeNhtsaPrefix(rawCampaign: String): String {
        val cleaned = rawCampaign.uppercase(Locale.US).replace(Regex("[\\s\\-]+"), "").trim()
        if (cleaned.isEmpty() || cleaned == "NA" || cleaned == "N/A") return ""
        return if (Regex("^\\d{2}[A-Z]\\d{3}000$").matches(cleaned)) cleaned.substring(0, 6) else cleaned
    }

    private fun extractOemRecallCode(vararg texts: String): String {
        val combined = texts.map { it.trim() }.filter { it.isNotEmpty() }.joinToString(" ")
        if (combined.isEmpty()) return ""
        val patterns = listOf(
            Regex(
                "(?:number\\s+for\\s+this\\s+recall\\s+is|recall\\s+number\\s+(?:for\\s+this\\s+recall\\s+)?is|campaign\\s+number\\s+is)\\s+([A-Z0-9][A-Z0-9\\-]{1,14})",
                RegexOption.IGNORE_CASE
            ),
            Regex(
                "manufacturer(?:'s)?\\s+recall\\s+(?:number|code|id)\\s*[:#]?\\s*([A-Z0-9][A-Z0-9\\-]{1,14})",
                RegexOption.IGNORE_CASE
            )
        )
        for (re in patterns) {
            val m = re.find(combined)
            val cand = m?.groupValues?.getOrNull(1)
                ?.replace(Regex("[.,;:]+$"), "")
                ?.uppercase(Locale.US)
                ?.trim()
                ?: continue
            if (cand.length >= 2 && cand.any { it.isDigit() }) return cand
        }
        return ""
    }

    private fun encodeVinUtf16LeBase64(vin: String): String {
        val upper = vin.trim().uppercase(Locale.US)
        val bytes = ByteArray(upper.length * 2)
        for (i in upper.indices) {
            val code = upper[i].code
            bytes[i * 2] = (code and 0xff).toByte()
            bytes[i * 2 + 1] = ((code shr 8) and 0xff).toByte()
        }
        return Base64.encodeToString(bytes, Base64.NO_WRAP)
    }

    private data class NativeVinOpenRecall(
        val nhtsaPrefix: String,
        val oemRecallNumber: String,
        val description: String,
        val statusText: String
    )

    private fun fetchNativeVinOpenRecalls(vin: String): Pair<Boolean, List<NativeVinOpenRecall>> {
        return try {
            val sv = URLEncoder.encode(encodeVinUtf16LeBase64(vin), "UTF-8")
            val html = httpGetText("$PRESTON_AUTOCHECK_URL?sv=$sv&ac=$PRESTON_AUTOCHECK_ACCOUNT", 10_000)
            if (html.isBlank() ||
                (!Regex("Open\\s+Recall\\s+Check", RegexOption.IGNORE_CASE).containsMatchIn(html) &&
                    !html.contains("id=\"recallSection\""))
            ) {
                return Pair(false, emptyList())
            }
            val noOpen = Regex("\\bNo\\s+Open\\s+Recalls\\b", RegexOption.IGNORE_CASE).containsMatchIn(html) ||
                Regex("AutoCheck\\s+found\\s+no\\s+open\\s+recalls", RegexOption.IGNORE_CASE).containsMatchIn(html)
            val openItems = mutableListOf<NativeVinOpenRecall>()
            val secIdx = html.indexOf("id=\"recallSection\"")
            if (secIdx >= 0) {
                val afterSec = html.substring(secIdx)
                val bodyStart = afterSec.indexOf("<div class=\"rTableBody\">")
                val mobileMarker = afterSec.indexOf("<!-- Mobile -->")
                val serviceMarker = afterSec.indexOf("id=\"serviceHistorySummary\"")
                val endBound = when {
                    mobileMarker > bodyStart -> mobileMarker
                    serviceMarker > bodyStart -> serviceMarker
                    else -> afterSec.length.coerceAtMost(16_000)
                }
                if (bodyStart >= 0 && endBound > bodyStart) {
                    val tableHtml = afterSec.substring(bodyStart, endBound)
                    val rows = tableHtml.split(Regex("<div\\s+class=\"rTableRow\">", RegexOption.IGNORE_CASE))
                    for (rIdx in 1 until rows.size) {
                        val cells = Regex(
                            "<div\\s+class=\"rTableCell[^\"]*\">([\\s\\S]*?)</div>",
                            RegexOption.IGNORE_CASE
                        ).findAll(rows[rIdx]).map { m ->
                            m.groupValues[1]
                                .replace(Regex("<br\\s*/?>", RegexOption.IGNORE_CASE), " | ")
                                .replace(Regex("<[^>]+>"), " ")
                                .replace("&nbsp;", " ")
                                .replace("&amp;", "&")
                                .replace(Regex("\\s+"), " ")
                                .trim()
                        }.toList()
                        if (cells.size < 3) continue
                        val idsParts = cells[2].replace("|", " ").split("/").map { it.trim() }
                        val nhtsaPref = normalizeNhtsaPrefix(idsParts.getOrElse(0) { "" })
                        val rawOem = idsParts.getOrElse(1) { "" }.uppercase(Locale.US).replace(Regex("\\s+"), "")
                        val oemNum = if (rawOem != "NA" && rawOem != "N/A") rawOem else ""
                        val descRaw = cells.getOrElse(3) { "" }
                        var statusTxt = ""
                        val descSegs = mutableListOf<String>()
                        for (seg in descRaw.split("|").map { it.trim() }.filter { it.isNotEmpty() }) {
                            val st = Regex("^Status:\\s*(.+)$", RegexOption.IGNORE_CASE).find(seg)
                            if (st != null) {
                                statusTxt = st.groupValues[1].trim()
                            } else {
                                descSegs.add(seg)
                            }
                        }
                        openItems.add(
                            NativeVinOpenRecall(
                                nhtsaPrefix = nhtsaPref,
                                oemRecallNumber = oemNum,
                                description = descSegs.joinToString(" — ").ifEmpty { descRaw },
                                statusText = statusTxt
                            )
                        )
                    }
                }
            }
            val verified = noOpen || openItems.isNotEmpty() ||
                Regex("AutoCheck\\s+found\\s*<span[^>]*>\\s*\\d+\\s*</span>\\s*open\\s+recall", RegexOption.IGNORE_CASE)
                    .containsMatchIn(html)
            Pair(verified, openItems)
        } catch (_: Exception) {
            Pair(false, emptyList())
        }
    }

    private fun fetchNativeVinRecalls(
        vin: String,
        overridesObj: JSONObject
    ): List<NativeRecallCampaign>? {
        return try {
            val decodeJsonStr = httpGetText("$VPIC_BASE/DecodeVinValuesExtended/$vin?format=json", 12_000)
            if (decodeJsonStr.isBlank()) return null
            val decodeRoot = JSONObject(decodeJsonStr)
            val row = decodeRoot.optJSONArray("Results")?.optJSONObject(0) ?: return null
            val make = row.optString("Make", "").trim()
            val model = row.optString("Model", "").trim()
            val year = row.optString("ModelYear", "").trim()
            if (make.isEmpty() || model.isEmpty() || year.isEmpty()) return null

            val openPair = fetchNativeVinOpenRecalls(vin)
            val vinOpenVerified = openPair.first
            val openList = openPair.second

            val nhtsaUrl = "$NHTSA_API_BASE/recalls/recallsByVehicle?make=${URLEncoder.encode(make, "UTF-8")}" +
                "&model=${URLEncoder.encode(model, "UTF-8")}&modelYear=${URLEncoder.encode(year, "UTF-8")}"
            val recallsStr = httpGetText(nhtsaUrl, 12_000)
            val rawArr = if (recallsStr.isNotBlank()) {
                JSONObject(recallsStr).optJSONArray("results") ?: JSONArray()
            } else {
                JSONArray()
            }

            val matchedOpenIndices = HashSet<Int>()
            val out = mutableListOf<NativeRecallCampaign>()

            for (i in 0 until rawArr.length()) {
                val r = rawArr.optJSONObject(i) ?: continue
                val campaignNum = r.optString("NHTSACampaignNumber", "").trim()
                val summary = r.optString("Summary", "").trim()
                val remedy = r.optString("Remedy", "").trim()
                val notes = r.optString("Notes", "").trim()
                val recPrefix = normalizeNhtsaPrefix(campaignNum)
                val recOem = extractOemRecallCode(remedy, summary, notes)

                var matchedOpen: NativeVinOpenRecall? = null
                for (oi in openList.indices) {
                    val item = openList[oi]
                    val prefMatch = recPrefix.isNotEmpty() && item.nhtsaPrefix.isNotEmpty() && recPrefix == item.nhtsaPrefix
                    val oemMatch = recOem.isNotEmpty() && item.oemRecallNumber.isNotEmpty() && recOem == item.oemRecallNumber
                    if (prefMatch || oemMatch) {
                        matchedOpen = item
                        matchedOpenIndices.add(oi)
                        break
                    }
                }

                val finalOem = recOem.ifEmpty { matchedOpen?.oemRecallNumber ?: "" }
                val manualStatus = overridesObj.optString("$vin::$campaignNum", "").trim().lowercase(Locale.US)
                val noRemedy = isNativeRemedyUnavailableText(remedy, matchedOpen?.statusText ?: "")

                when {
                    manualStatus == "complete" -> {
                        out.add(NativeRecallCampaign(campaignNum, finalOem, "", "complete", !noRemedy))
                    }
                    manualStatus == "incomplete" -> {
                        out.add(
                            NativeRecallCampaign(
                                campaignNum,
                                finalOem,
                                "",
                                if (noRemedy) "incomplete_no_remedy" else "incomplete",
                                !noRemedy
                            )
                        )
                    }
                    matchedOpen != null -> {
                        val openNoRemedy = isNativeRemedyUnavailableText(remedy, matchedOpen.statusText)
                        out.add(
                            NativeRecallCampaign(
                                campaignNum,
                                finalOem,
                                "Confirmed Open on This VIN",
                                if (openNoRemedy) "incomplete_no_remedy" else "incomplete",
                                !openNoRemedy
                            )
                        )
                    }
                    vinOpenVerified -> {
                        out.add(NativeRecallCampaign(campaignNum, finalOem, "", "complete", true))
                    }
                    else -> {
                        out.add(NativeRecallCampaign(campaignNum, finalOem, "", "unverified", !noRemedy))
                    }
                }
            }

            for (oi in openList.indices) {
                if (matchedOpenIndices.contains(oi)) continue
                val openItem = openList[oi]
                val campaignNum = when {
                    openItem.nhtsaPrefix.isNotEmpty() -> "${openItem.nhtsaPrefix}000"
                    openItem.oemRecallNumber.isNotEmpty() -> "OEM-${openItem.oemRecallNumber}"
                    else -> "OPEN-${oi + 1}"
                }
                val manualStatus = overridesObj.optString("$vin::$campaignNum", "").trim().lowercase(Locale.US)
                val openNoRemedy = isNativeRemedyUnavailableText(openItem.statusText, openItem.description)
                val compStatus = when (manualStatus) {
                    "complete" -> "complete"
                    else -> if (openNoRemedy) "incomplete_no_remedy" else "incomplete"
                }
                out.add(
                    NativeRecallCampaign(
                        campaignNum,
                        openItem.oemRecallNumber,
                        "Confirmed Open on This VIN",
                        compStatus,
                        !openNoRemedy
                    )
                )
            }

            out
        } catch (_: Exception) {
            null
        }
    }

    private fun createNativeRecallFixCalendarAppointment(
        context: Context,
        guestId: String,
        guestName: String,
        guestPhone: String,
        vin: String,
        modelLabel: String,
        vehicleTitle: String,
        location: String,
        recallSummary: String,
        timeZoneId: String,
        nowIso: String
    ): JSONObject {
        val localCal = Calendar.getInstance()
        val nowMin = localCal.get(Calendar.HOUR_OF_DAY) * 60 + localCal.get(Calendar.MINUTE)
        var durationMin = 30
        val startMin = when {
            nowMin < 9 * 60 + 30 -> 10 * 60
            nowMin <= 17 * 60 -> ((nowMin + 30 + 14) / 15) * 15
            nowMin <= 23 * 60 + 15 -> ((nowMin + 15 + 4) / 5) * 5
            else -> {
                val s = (nowMin + 1).coerceAtMost(23 * 60 + 45)
                val rem = (23 * 60 + 58) - s
                durationMin = if (rem >= 10) rem else 10
                s
            }
        }
        val startCal = (localCal.clone() as Calendar).apply {
            set(Calendar.HOUR_OF_DAY, startMin / 60)
            set(Calendar.MINUTE, startMin % 60)
            set(Calendar.SECOND, 0)
            set(Calendar.MILLISECOND, 0)
        }
        val maxEndCal = (localCal.clone() as Calendar).apply {
            set(Calendar.HOUR_OF_DAY, 23)
            set(Calendar.MINUTE, 58)
            set(Calendar.SECOND, 0)
            set(Calendar.MILLISECOND, 0)
        }
        val rawEndMs = startCal.timeInMillis + durationMin * 60_000L
        val endMs = rawEndMs.coerceAtMost(maxEndCal.timeInMillis)

        val title = "Call $guestName — Recall Fix Available: $modelLabel"
        val descLines = mutableListOf(
            "Recall Watch Fix Alert for $guestName",
            if (guestPhone.isNotEmpty()) "Phone: $guestPhone" else "",
            "Vehicle: ${vehicleTitle.ifEmpty { modelLabel }}",
            "VIN: $vin",
            if (recallSummary.isNotEmpty()) "Status: $recallSummary" else ""
        ).filter { it.isNotEmpty() }
        val description = descLines.joinToString("\n")

        val insertRes = MainActivity.insertCalendarEventWithContext(
            context = context,
            title = title,
            description = description,
            location = location,
            startEpochMs = startCal.timeInMillis,
            endEpochMs = endMs,
            timeZoneId = timeZoneId
        )

        val finalStartMs = (insertRes["startEpochMs"] as? Long) ?: startCal.timeInMillis
        val finalEndMs = (insertRes["endEpochMs"] as? Long) ?: endMs
        val createdNative = insertRes["created"] == true
        val externalId = (insertRes["eventId"] as? String) ?: ""
        val provider = if (createdNative) "android_calendar_provider" else "in_app_calendar"

        val localIsoFmt = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss.SSS", Locale.US)
        val dateOnlyFmt = SimpleDateFormat("yyyy-MM-dd", Locale.US)

        return JSONObject().apply {
            put("id", "cal-recall-fix-$guestId-$vin")
            put("guestId", guestId)
            put("guestName", guestName)
            put("guestPhone", guestPhone)
            put("eventDate", dateOnlyFmt.format(Date(finalStartMs)))
            put("startAt", localIsoFmt.format(Date(finalStartMs)))
            put("endAt", localIsoFmt.format(Date(finalEndMs)))
            put("title", title)
            put("description", description)
            put("location", location)
            put("vehicleSummary", "$modelLabel • Recall Fix Available")
            put("externalEventId", externalId)
            put("calendarLink", "")
            put("provider", provider)
            put("createdAt", nowIso)
        }
    }

    private fun httpGetText(urlStr: String, timeoutMs: Int = 10_000): String {
        val conn = (URL(urlStr).openConnection() as HttpURLConnection).apply {
            requestMethod = "GET"
            connectTimeout = timeoutMs
            readTimeout = timeoutMs
            setRequestProperty(
                "User-Agent",
                "Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Mobile Safari/537.36"
            )
            setRequestProperty("Accept", "application/json,text/html,*/*")
        }
        return try {
            if (conn.responseCode in 200..299) {
                conn.inputStream.bufferedReader().use { it.readText() }
            } else {
                ""
            }
        } finally {
            conn.disconnect()
        }
    }
}
