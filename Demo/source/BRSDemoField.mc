using Toybox.WatchUi as WatchUi;
using Toybox.Graphics as Gfx;
using Toybox.Attention as Attention;
using Toybox.Application.Properties as Properties;

class BRSDemoField extends WatchUi.DataField {

    // =========================
    // BASIC / FREE CONFIG
    // =========================
    var fcMax = 190.0;
    var alertThreshold = 30.0;

    // 0 = run, 1 = bike, 2 = trail, 3 = indoor
    var sportMode = 0;

    // =========================
    // STATE
    // =========================
    var brs = 100.0;
    var hsi = 0.0;
    var msg = "OK";

    var fcRelSmooth = 0.65;
    var calRateSmooth = 0.0;
    var elevRateSmooth = 0.0;

    var highIntensitySeconds = 0.0;

    var lastCalories = null;
    var lastAscent = null;
    var lastTimerSec = null;
    var lastAlertTime = -9999.0;
    // =========================
    // 5-MIN CONFIRMATION WINDOW
    // =========================
    var minuteStartSec = null;
    var minuteSamples = 0.0;

    var minuteBrsSum = 0.0;
    var minuteHsiSum = 0.0;
    var minuteFcSum = 0.0;

    var brsMinuteWindow = [100.0, 100.0, 100.0, 100.0, 100.0];
    var hsiMinuteWindow = [0.0, 0.0, 0.0, 0.0, 0.0];
    var fcMinuteWindow = [0.0, 0.0, 0.0, 0.0, 0.0];

    var minuteWindowIndex = 0;
    var completedMinuteWindows = 0;

    var brsAvg5 = 100.0;
    var hsiAvg5 = 0.0;
    var fcAvg5 = 0.0;

    var lastAlertState = 0;

    function initialize() {
        DataField.initialize();
        loadSettings();
    }

    function compute(info) {
        loadSettings();
        updateBRS(info);
        return brs;
    }

    function onUpdate(dc) {
        draw(dc);
    }

    // =========================
    // MAIN BASIC ALGORITHM
    // =========================
    function updateBRS(info) {

        if (info == null) {
            return;
        }

        var hr = readHeartRate(info);

        if (hr == null || hr <= 0) {
            msg = "NO FC";
            return;
        }

        var timerSec = readTimerSeconds(info);
        var elapsedSec = readElapsedSeconds(info);
        var calories = readCalories(info);
        var ascent = readAscent(info);

        if (lastTimerSec == null) {
            lastTimerSec = timerSec;
            lastCalories = calories;
            lastAscent = ascent;
            fcRelSmooth = clamp(hr / fcMax, 0.0, 1.2);
            return;
        }

        var dt = timerSec - lastTimerSec;

        if (dt <= 0.0 || dt > 20.0) {
            dt = 1.0;
        }

        // =========================
        // 1. BASIC SPORT PROFILE
        // =========================
        var hardCalRate = 18.0;
        var hardElevRate = 12.0;
        var highIntensityLimit = 0.82;

        if (sportMode == 1) {
            // Bike
            hardCalRate = 21.0;
            hardElevRate = 15.0;
            highIntensityLimit = 0.80;
        }
        else if (sportMode == 2) {
            // Trail
            hardCalRate = 19.0;
            hardElevRate = 9.0;
            highIntensityLimit = 0.80;
        }
        else if (sportMode == 3) {
            // Indoor
            hardCalRate = 20.0;
            hardElevRate = 999.0;
            highIntensityLimit = 0.82;
        }

        // =========================
        // 2. HEART RATE RELATIVE
        // =========================
        var fcRel = clamp(hr / fcMax, 0.0, 1.2);
        fcRelSmooth = ema(fcRelSmooth, fcRel, dt, 120.0);

        // =========================
        // 3. HIGH INTENSITY TIME
        // =========================
        if (fcRelSmooth >= highIntensityLimit) {
            highIntensitySeconds += dt;
        } else {
            highIntensitySeconds -= dt * 0.20;

            if (highIntensitySeconds < 0.0) {
                highIntensitySeconds = 0.0;
            }
        }

        var tFactor = clamp(highIntensitySeconds / 2700.0, 0.0, 1.0);

        // =========================
        // 4. CALORIE RATE
        // =========================
        var calDelta = calories - lastCalories;

        if (calDelta < 0.0) {
            calDelta = 0.0;
        }

        var calRatePerMinute = (calDelta / dt) * 60.0;

        if (calRateSmooth <= 0.0) {
            calRateSmooth = calRatePerMinute;
        } else {
            calRateSmooth = ema(calRateSmooth, calRatePerMinute, dt, 180.0);
        }

        var calFactor = clamp(calRateSmooth / hardCalRate, 0.0, 1.0);

        // =========================
        // 5. ELEVATION LOAD
        // =========================
        var elevDelta = ascent - lastAscent;

        if (elevDelta < 0.0) {
            elevDelta = 0.0;
        }

        var elevRatePerMinute = (elevDelta / dt) * 60.0;

        if (elevRateSmooth <= 0.0) {
            elevRateSmooth = elevRatePerMinute;
        } else {
            elevRateSmooth = ema(elevRateSmooth, elevRatePerMinute, dt, 180.0);
        }

        var elevFactor = clamp(elevRateSmooth / hardElevRate, 0.0, 1.0);

        // =========================
        // 6. BASIC RISK MODEL
        // =========================
        var intensityFactor = clamp((fcRelSmooth - 0.60) / 0.35, 0.0, 1.0);
        var durationFactor = clamp(elapsedSec / 10800.0, 0.0, 1.0);

        var risk =
            0.38 * intensityFactor +
            0.22 * tFactor +
            0.22 * calFactor +
            0.10 * elevFactor +
            0.08 * durationFactor;

        risk = clamp(risk, 0.0, 1.0);

        brs = clamp(100.0 * (1.0 - risk), 0.0, 100.0);

        // =========================
        // 7. BASIC HYDRATION INDEX
        // =========================
        hsi = 100.0 * (
            0.42 * fcRelSmooth +
            0.25 * durationFactor +
            0.20 * calFactor +
            0.13 * elevFactor
        );

        hsi = clamp(hsi, 0.0, 100.0);

        msg = getMessage();

        // Primero actualizamos la media confirmada de 5 minutos
        updateFiveMinuteAverages(timerSec);

        // Solo vibramos si la alerta se mantiene en la media de 5 minutos
        triggerVibration(timerSec);

        lastCalories = calories;
        lastAscent = ascent;
        lastTimerSec = timerSec;
    }

    // =========================
    // GENERAL BASIC MESSAGE LOGIC
    // =========================
    function getMessage() {

        if (brs < alertThreshold && hsi > 70.0) {
            return "CHECK BOTH";
        }
        else if (brs < alertThreshold) {
            return "FUEL CHECK";
        }
        else if (hsi > 70.0) {
            return "HYD CHECK";
        }
        else if (brs < 40.0) {
            return "ENERGY LOW";
        }
        else if (fcRelSmooth > 0.88) {
            return "EASE LOAD";
        }

        return "OK";
    }

    // =========================
    // DRAW
    // =========================
    function draw(dc) {

    dc.setColor(Gfx.COLOR_WHITE, Gfx.COLOR_BLACK);
    dc.clear();

    var w = dc.getWidth();
    var h = dc.getHeight();

    var color = getRiskColor();

    // DiseÃ±o compacto para campos pequeÃ±os
    if (h < 90) {
        dc.setColor(color, Gfx.COLOR_BLACK);

        dc.drawText(
            w / 2,
            h * 0.10,
            Gfx.FONT_XTINY,
            getSportLabel(),
            Gfx.TEXT_JUSTIFY_CENTER
        );

        dc.drawText(
            w / 2,
            h * 0.36,
            Gfx.FONT_LARGE,
            brs.format("%.0f"),
            Gfx.TEXT_JUSTIFY_CENTER
        );

        dc.drawText(
            w / 2,
            h * 0.72,
            Gfx.FONT_XTINY,
            msg,
            Gfx.TEXT_JUSTIFY_CENTER
        );

        drawProgressBar(dc, 4, h - 7, w - 8, 4, brs, color);
        return;
    }

    // DiseÃ±o normal
    dc.setColor(Gfx.COLOR_LT_GRAY, Gfx.COLOR_BLACK);

    dc.drawText(
        w / 2,
        h * 0.08,
        Gfx.FONT_XTINY,
        getSportLabel(),
        Gfx.TEXT_JUSTIFY_CENTER
    );

    dc.setColor(Gfx.COLOR_WHITE, Gfx.COLOR_BLACK);

    dc.drawText(
        w / 2,
        h * 0.22,
        Gfx.FONT_SMALL,
        "BRS BASIC",
        Gfx.TEXT_JUSTIFY_CENTER
    );

    dc.setColor(color, Gfx.COLOR_BLACK);

    dc.drawText(
        w / 2,
        h * 0.43,
        Gfx.FONT_LARGE,
        brs.format("%.0f"),
        Gfx.TEXT_JUSTIFY_CENTER
    );

    drawStatusPill(dc, msg, h * 0.68, color);

    dc.setColor(Gfx.COLOR_LT_GRAY, Gfx.COLOR_BLACK);

    dc.drawText(
        w / 2,
        h * 0.84,
        Gfx.FONT_XTINY,
        "H" + hsi.format("%.0f"),
        Gfx.TEXT_JUSTIFY_CENTER
    );

    drawProgressBar(dc, 8, h - 10, w - 16, 5, brs, color);
}

function getRiskColor() {

    if (brs < alertThreshold) {
        return Gfx.COLOR_RED;
    }
    else if (brs < 40.0) {
        return Gfx.COLOR_ORANGE;
    }
    else if (brs < 70.0) {
        return Gfx.COLOR_YELLOW;
    }

    return Gfx.COLOR_GREEN;
}

function drawProgressBar(dc, x, y, width, height, value, color) {

    var safeValue = clamp(value, 0.0, 100.0);
    var fillWidth = ((width * safeValue) / 100.0).toNumber();

    dc.setColor(Gfx.COLOR_DK_GRAY, Gfx.COLOR_BLACK);
    dc.fillRoundedRectangle(x, y, width, height, height / 2);

    dc.setColor(color, Gfx.COLOR_BLACK);
    dc.fillRoundedRectangle(x, y, fillWidth, height, height / 2);
}

function drawStatusPill(dc, text, y, color) {

    var w = dc.getWidth();

    var textWidth = dc.getTextWidthInPixels(text, Gfx.FONT_XTINY);
    var pillWidth = textWidth + 18;
    var pillHeight = 18;

    var x = (w - pillWidth) / 2;

    dc.setColor(color, Gfx.COLOR_BLACK);
    dc.fillRoundedRectangle(x, y, pillWidth, pillHeight, 9);

    dc.setColor(Gfx.COLOR_BLACK, color);
    dc.drawText(
        w / 2,
        y + 3,
        Gfx.FONT_XTINY,
        text,
        Gfx.TEXT_JUSTIFY_CENTER
    );
}

    function getSportLabel() {
        if (sportMode == 1) {
            return "BIKE";
        }
        else if (sportMode == 2) {
            return "TRAIL";
        }
        else if (sportMode == 3) {
            return "INDOOR";
        }

        return "RUN";
    }

    // =========================
    // VIBRATION ALERT
    // =========================
    function triggerVibration(timeSec) {

    var alertState = getConfirmedAlertState();

    // Si no hay alerta confirmada, reseteamos el estado.
    if (alertState == 0) {
        lastAlertState = 0;
        return;
    }

    // Si es la misma alerta sostenida, no repetir antes de 10 minutos.
    if (alertState == lastAlertState && timeSec - lastAlertTime < 600.0) {
        return;
    }

    // Si cambia el tipo de alerta, mínimo 3 minutos entre vibraciones.
    if (timeSec - lastAlertTime < 180.0) {
        return;
    }

    try {
        Attention.vibrate([
            new Attention.VibeProfile(100, 700)
        ]);
    } catch(e) {}

    lastAlertState = alertState;
    lastAlertTime = timeSec;
}

    function updateFiveMinuteAverages(timeSec) {

    if (minuteStartSec == null) {
        minuteStartSec = timeSec;
    }

    minuteBrsSum += brs;
    minuteHsiSum += hsi;
    minuteFcSum += fcRelSmooth;
    minuteSamples += 1.0;

    if (timeSec - minuteStartSec >= 60.0) {

        var samples = minuteSamples;

        if (samples <= 0.0) {
            samples = 1.0;
        }

        brsMinuteWindow[minuteWindowIndex] = minuteBrsSum / samples;
        hsiMinuteWindow[minuteWindowIndex] = minuteHsiSum / samples;
        fcMinuteWindow[minuteWindowIndex] = minuteFcSum / samples;

        minuteWindowIndex += 1;

        if (minuteWindowIndex >= 5) {
            minuteWindowIndex = 0;
        }

        if (completedMinuteWindows < 5) {
            completedMinuteWindows += 1;
        }

        minuteBrsSum = 0.0;
        minuteHsiSum = 0.0;
        minuteFcSum = 0.0;
        minuteSamples = 0.0;
        minuteStartSec = timeSec;

        recomputeFiveMinuteAverages();
    }
}

function recomputeFiveMinuteAverages() {

    if (completedMinuteWindows <= 0) {
        return;
    }

    var brsSum = 0.0;
    var hsiSum = 0.0;
    var fcSum = 0.0;

    var i = 0;

    while (i < completedMinuteWindows) {
        brsSum += brsMinuteWindow[i];
        hsiSum += hsiMinuteWindow[i];
        fcSum += fcMinuteWindow[i];

        i += 1;
    }

    brsAvg5 = brsSum / completedMinuteWindows;
    hsiAvg5 = hsiSum / completedMinuteWindows;
    fcAvg5 = fcSum / completedMinuteWindows;
}

function getConfirmedAlertState() {

    // No vibramos hasta tener 5 minutos completos.
    if (completedMinuteWindows < 5) {
        return 0;
    }

    if (brsAvg5 < alertThreshold && hsiAvg5 > 70.0) {
        return 4;
    }

    if (brsAvg5 < alertThreshold) {
        return 3;
    }

    if (hsiAvg5 > 70.0) {
        return 2;
    }

    if (brsAvg5 < 40.0) {
        return 1;
    }

    if (fcAvg5 > 0.88) {
        return 1;
    }

    return 0;
}

    // =========================
    // SETTINGS
    // =========================
    function loadSettings() {

        fcMax = readPropNumber("fcMax", 190.0);
        alertThreshold = readPropNumber("alertThreshold", 30.0);
        sportMode = readPropNumber("sportMode", 0.0).toNumber();

        fcMax = clamp(fcMax, 120.0, 230.0);
        alertThreshold = clamp(alertThreshold, 15.0, 60.0);
    }

    function readPropNumber(key, defaultValue) {

        try {
            var v = Properties.getValue(key);

            if (v != null) {
                return v.toFloat();
            }
        } catch(e) {}

        return defaultValue;
    }

    // =========================
    // ACTIVITY INFO READERS
    // =========================
    function readHeartRate(info) {
        if (info has :currentHeartRate && info.currentHeartRate != null) {
            return info.currentHeartRate.toFloat();
        }

        return null;
    }

    function readCalories(info) {
        if (info has :calories && info.calories != null) {
            return info.calories.toFloat();
        }

        return 0.0;
    }

    function readAscent(info) {
        if (info has :totalAscent && info.totalAscent != null) {
            return info.totalAscent.toFloat();
        }

        return 0.0;
    }

    function readTimerSeconds(info) {
        if (info has :timerTime && info.timerTime != null) {
            return info.timerTime.toFloat() / 1000.0;
        }

        return readElapsedSeconds(info);
    }

    function readElapsedSeconds(info) {
        if (info has :elapsedTime && info.elapsedTime != null) {
            return info.elapsedTime.toFloat() / 1000.0;
        }

        return 0.0;
    }

    // =========================
    // UTILS
    // =========================
    function ema(oldValue, newValue, dt, windowSec) {
        var alpha = clamp(dt / windowSec, 0.01, 0.40);
        return oldValue + alpha * (newValue - oldValue);
    }

    function clamp(x, minVal, maxVal) {
        if (x < minVal) {
            return minVal;
        }

        if (x > maxVal) {
            return maxVal;
        }

        return x;
    }
}
