using Toybox.WatchUi as WatchUi;
using Toybox.Graphics as Gfx;
using Toybox.Attention as Attention;
using Toybox.Application.Properties as Properties;
using Toybox.Application.Storage as Storage;

class BRSProField extends WatchUi.DataField {

    // =========================
    // USER SETTINGS / PRO CONFIG
    // =========================
    var fcMax = 190.0;
    var alertThreshold = 32.0;

    // 0 = run, 1 = bike, 2 = trail, 3 = indoor
    var sportMode = 0;

    // 0.70 = menos sensible, 1.00 = normal, 1.35 = mÃ¡s sensible
    var sensitivity = 1.0;

    // Solo Ãºtil si hay potencia
    var ftp = 250.0;

    // Reserva estimada de carbohidratos
    var carbBudgetGrams = 220.0;

    // 0 = frÃ­o, 1 = normal, 2 = calor
    var heatMode = 1;

    // 0 = sin feedback, 1 = mejor, 2 = peor
    var feedbackMode = 0;

    // =========================
    // STATE
    // =========================
    var brs = 100.0;
    var hsi = 0.0;
    var msg = "OK";

    var fcRelSmooth = 0.65;
    var calRateSmooth = 0.0;
    var elevRateSmooth = 0.0;
    var powerRelSmooth = 0.0;

    var highIntensitySeconds = 0.0;
    var carbSpentGrams = 0.0;

    var lastCalories = null;
    var lastAscent = null;
    var lastTimerSec = null;
    var lastAlertTime = -9999.0;

    var adaptiveBias = 0.0;
    // =========================
    // 5-MIN CONFIRMATION WINDOW
    // =========================
    var minuteStartSec = null;
    var minuteSamples = 0.0;

    var minuteBrsSum = 0.0;
    var minuteHsiSum = 0.0;
    var minuteFcSum = 0.0;
    var minuteEnergySum = 0.0;
    var minuteIntensitySum = 0.0;

    var brsMinuteWindow = [100.0, 100.0, 100.0, 100.0, 100.0];
    var hsiMinuteWindow = [0.0, 0.0, 0.0, 0.0, 0.0];
    var fcMinuteWindow = [0.0, 0.0, 0.0, 0.0, 0.0];
    var energyMinuteWindow = [0.0, 0.0, 0.0, 0.0, 0.0];
    var intensityMinuteWindow = [0.0, 0.0, 0.0, 0.0, 0.0];

    var minuteWindowIndex = 0;
    var completedMinuteWindows = 0;

    var brsAvg5 = 100.0;
    var hsiAvg5 = 0.0;
    var fcAvg5 = 0.0;
    var energyAvg5 = 0.0;
    var intensityAvg5 = 0.0;

var lastAlertState = 0;

    // Debug / display variables
    var intensityFactor = 0.0;
    var carbFactor = 0.0;
    var elevFactor = 0.0;
    var calFactor = 0.0;

    function initialize() {
        DataField.initialize();
        loadSettings();
        loadAdaptiveState();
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
    // MAIN PRO ALGORITHM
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
        var power = readPower(info);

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
        // 1. SPORT PROFILE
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
        // 2. HEART RATE LOAD
        // =========================
        var fcRel = clamp(hr / fcMax, 0.0, 1.2);
        fcRelSmooth = ema(fcRelSmooth, fcRel, dt, 120.0);

        // =========================
        // 3. POWER LOAD, IF AVAILABLE
        // =========================
        var powerFactor = 0.0;

        if (power != null && power > 0.0 && ftp > 0.0) {

            var powerRel = clamp(power / ftp, 0.0, 1.8);

            if (powerRelSmooth <= 0.0) {
                powerRelSmooth = powerRel;
            } else {
                powerRelSmooth = ema(powerRelSmooth, powerRel, dt, 90.0);
            }

            powerFactor = clamp((powerRelSmooth - 0.55) / 0.50, 0.0, 1.0);
        }

        var hrIntensity = clamp((fcRelSmooth - 0.58) / 0.37, 0.0, 1.0);
        intensityFactor = maxF(hrIntensity, powerFactor);

        // =========================
        // 4. HIGH INTENSITY TIME
        // =========================
        if (fcRelSmooth >= highIntensityLimit || powerFactor > 0.70) {
            highIntensitySeconds += dt;
        } else {
            highIntensitySeconds -= dt * 0.15;

            if (highIntensitySeconds < 0.0) {
                highIntensitySeconds = 0.0;
            }
        }

        var tFactor = clamp(highIntensitySeconds / 3600.0, 0.0, 1.0);

        // =========================
        // 5. CALORIE RATE
        // =========================
        var calRatePerMinute = readEnergyExpenditure(info);

        if (calRatePerMinute == null || calRatePerMinute <= 0.0) {

            var calDelta = calories - lastCalories;

            if (calDelta < 0.0) {
                calDelta = 0.0;
            }

            calRatePerMinute = (calDelta / dt) * 60.0;
        }

        if (calRateSmooth <= 0.0) {
            calRateSmooth = calRatePerMinute;
        } else {
            calRateSmooth = ema(calRateSmooth, calRatePerMinute, dt, 180.0);
        }

        calFactor = clamp(calRateSmooth / hardCalRate, 0.0, 1.0);

        // =========================
        // 6. ELEVATION LOAD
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

        elevFactor = clamp(elevRateSmooth / hardElevRate, 0.0, 1.0);

        // =========================
        // 7. ENERGY DEPLETION MODEL
        // =========================
        var carbShare = clamp((fcRelSmooth - 0.50) / 0.45, 0.20, 0.90);

        if (powerFactor > 0.0) {
            carbShare = maxF(
                carbShare,
                clamp((powerRelSmooth - 0.50) / 0.55, 0.25, 0.92)
            );
        }

        var carbKcalThisStep = calRateSmooth * carbShare * (dt / 60.0);
        carbSpentGrams += carbKcalThisStep / 4.0;

        carbFactor = clamp(carbSpentGrams / carbBudgetGrams, 0.0, 1.0);

        // =========================
        // 8. HYDRATION STRESS INDEX
        // =========================
        var durationFactor = clamp(elapsedSec / 10800.0, 0.0, 1.0);

        var heatFactor = 0.18;

        if (heatMode == 0) {
            heatFactor = 0.05;
        }
        else if (heatMode == 1) {
            heatFactor = 0.18;
        }
        else if (heatMode == 2) {
            heatFactor = 0.35;
        }

        hsi = 100.0 * (
            0.30 * fcRelSmooth +
            0.22 * durationFactor +
            0.20 * calFactor +
            0.13 * elevFactor +
            0.15 * heatFactor
        );

        hsi = clamp(hsi, 0.0, 100.0);

        // =========================
        // 9. USER FEEDBACK ADAPTATION
        // =========================
        updateAdaptiveBiasFromFeedback();

        // =========================
        // 10. FINAL RISK MODEL
        // =========================
        var hydrationPenalty = 0.0;

        if (hsi > 70.0) {
            hydrationPenalty = 0.05;
        }

        if (hsi > 82.0) {
            hydrationPenalty = 0.10;
        }

        var risk =
            0.28 * intensityFactor +
            0.24 * carbFactor +
            0.18 * tFactor +
            0.14 * calFactor +
            0.08 * elevFactor +
            0.08 * durationFactor +
            hydrationPenalty +
            adaptiveBias;

        risk = clamp(risk * sensitivity, 0.0, 1.0);

        brs = clamp(100.0 * (1.0 - risk), 0.0, 100.0);

        msg = getRecommendation();

        // Primero actualizamos la media confirmada de 5 minutos
        updateFiveMinuteAverages(timerSec);

        // Solo vibramos si la alerta se mantiene en la media de 5 minutos
        triggerVibration(timerSec);

        lastCalories = calories;
        lastAscent = ascent;
        lastTimerSec = timerSec;
    }

    // =========================
    // GENERAL PRO RECOMMENDATION ENGINE
    // =========================
    function getRecommendation() {

        var riskWindow = estimateRiskWindow();

        if (brs < 25.0 && hsi > 75.0) {
            return "HIGH RISK";
        }

        if (riskWindow == 1) {
            return "RISK SOON";
        }

        if (riskWindow == 2) {
            return "PLAN SOON";
        }

        if (carbFactor > 0.82) {
            return "ENERGY LOW";
        }

        if (carbFactor > 0.70 && intensityFactor > 0.70) {
            return "FUEL+EASE";
        }

        if (hsi > 82.0) {
            return "HYD HIGH";
        }

        if (hsi > 72.0 && fcRelSmooth > 0.82) {
            return "HYD CHECK";
        }

        if (fcRelSmooth > 0.92) {
            return "EASE LOAD";
        }

        if (intensityFactor > 0.88 && brs < 55.0) {
            return "LOAD HIGH";
        }

        if (elevFactor > 0.85 && brs < 60.0) {
            return "LOAD HIGH";
        }

        if (brs < alertThreshold) {
            return "FUEL CHECK";
        }

        if (brs < 45.0) {
            return "WATCH LOAD";
        }

        return "OK";
    }

    // =========================
    // GENERAL RISK WINDOW
    // =========================
    function estimateRiskWindow() {

        // 0 = sin ventana clara de riesgo
        // 1 = riesgo prÃ³ximo
        // 2 = conviene planificar pronto

        if (calRateSmooth <= 3.0) {
            return 0;
        }

        var carbShare = clamp((fcRelSmooth - 0.50) / 0.45, 0.20, 0.90);

        if (powerRelSmooth > 0.0) {
            carbShare = maxF(
                carbShare,
                clamp((powerRelSmooth - 0.50) / 0.55, 0.25, 0.92)
            );
        }

        var carbKcalPerMinute = calRateSmooth * carbShare;
        var carbGramsPerMinute = carbKcalPerMinute / 4.0;

        if (carbGramsPerMinute <= 0.1) {
            return 0;
        }

        var remainingCarbs = carbBudgetGrams - carbSpentGrams;

        if (remainingCarbs <= 0.0) {
            return 1;
        }

        var minutes = remainingCarbs / carbGramsPerMinute;

        if (hsi > 80.0) {
            minutes = minutes * 0.70;
        }
        else if (hsi > 70.0) {
            minutes = minutes * 0.85;
        }

        if (fcRelSmooth > 0.90) {
            minutes = minutes * 0.75;
        }

        if (minutes <= 15.0) {
            return 1;
        }

        if (minutes <= 35.0) {
            return 2;
        }

        return 0;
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
    var riskWindow = estimateRiskWindow();

    var riskText = "";

    if (riskWindow == 1) {
        riskText = "RISK+";
    }
    else if (riskWindow == 2) {
        riskText = "PLAN";
    }

    // DiseÃ±o compacto para campos pequeÃ±os
    if (h < 90) {
        dc.setColor(color, Gfx.COLOR_BLACK);

        dc.drawText(
            w / 2,
            h * 0.08,
            Gfx.FONT_XTINY,
            getSportLabel(),
            Gfx.TEXT_JUSTIFY_CENTER
        );

        dc.drawText(
            w / 2,
            h * 0.34,
            Gfx.FONT_LARGE,
            brs.format("%.0f"),
            Gfx.TEXT_JUSTIFY_CENTER
        );

        dc.drawText(
            w / 2,
            h * 0.68,
            Gfx.FONT_XTINY,
            msg,
            Gfx.TEXT_JUSTIFY_CENTER
        );

        drawProgressBar(dc, 4, h - 7, w - 8, 4, brs, color);
        return;
    }

    // DiseÃ±o normal PRO
    dc.setColor(Gfx.COLOR_LT_GRAY, Gfx.COLOR_BLACK);

    dc.drawText(
        w / 2,
        h * 0.06,
        Gfx.FONT_XTINY,
        getSportLabel(),
        Gfx.TEXT_JUSTIFY_CENTER
    );

    dc.setColor(Gfx.COLOR_WHITE, Gfx.COLOR_BLACK);

    dc.drawText(
        w / 2,
        h * 0.19,
        Gfx.FONT_SMALL,
        "BRS PRO",
        Gfx.TEXT_JUSTIFY_CENTER
    );

    dc.setColor(color, Gfx.COLOR_BLACK);

    dc.drawText(
        w / 2,
        h * 0.40,
        Gfx.FONT_LARGE,
        brs.format("%.0f"),
        Gfx.TEXT_JUSTIFY_CENTER
    );

    drawStatusPill(dc, msg, h * 0.63, color);

    var smallLine =
        "H" + hsi.format("%.0f") +
        "  E" + carbFactor.format("%.1f");

    if (riskText.length() > 0) {
        smallLine = smallLine + "  " + riskText;
    }

    dc.setColor(Gfx.COLOR_LT_GRAY, Gfx.COLOR_BLACK);

    dc.drawText(
        w / 2,
        h * 0.84,
        Gfx.FONT_XTINY,
        smallLine,
        Gfx.TEXT_JUSTIFY_CENTER
    );

    drawProgressBar(dc, 8, h - 10, w - 16, 5, brs, color);
}

function getRiskColor() {

    if (brs < alertThreshold) {
        return Gfx.COLOR_RED;
    }
    else if (brs < 45.0) {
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

    // Si no hay alerta confirmada, reseteamos estado.
    if (alertState == 0) {
        lastAlertState = 0;
        return;
    }

    // Misma alerta sostenida: máximo una vibración cada 10 minutos.
    if (alertState == lastAlertState && timeSec - lastAlertTime < 600.0) {
        return;
    }

    // Alerta distinta: mínimo 3 minutos entre vibraciones.
    if (timeSec - lastAlertTime < 180.0) {
        return;
    }

    try {
        Attention.vibrate([
            new Attention.VibeProfile(100, 300),
            new Attention.VibeProfile(0, 150),
            new Attention.VibeProfile(100, 600)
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
    minuteEnergySum += carbFactor;
    minuteIntensitySum += intensityFactor;
    minuteSamples += 1.0;

    if (timeSec - minuteStartSec >= 60.0) {

        var samples = minuteSamples;

        if (samples <= 0.0) {
            samples = 1.0;
        }

        brsMinuteWindow[minuteWindowIndex] = minuteBrsSum / samples;
        hsiMinuteWindow[minuteWindowIndex] = minuteHsiSum / samples;
        fcMinuteWindow[minuteWindowIndex] = minuteFcSum / samples;
        energyMinuteWindow[minuteWindowIndex] = minuteEnergySum / samples;
        intensityMinuteWindow[minuteWindowIndex] = minuteIntensitySum / samples;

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
        minuteEnergySum = 0.0;
        minuteIntensitySum = 0.0;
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
    var energySum = 0.0;
    var intensitySum = 0.0;

    var i = 0;

    while (i < completedMinuteWindows) {
        brsSum += brsMinuteWindow[i];
        hsiSum += hsiMinuteWindow[i];
        fcSum += fcMinuteWindow[i];
        energySum += energyMinuteWindow[i];
        intensitySum += intensityMinuteWindow[i];

        i += 1;
    }

    brsAvg5 = brsSum / completedMinuteWindows;
    hsiAvg5 = hsiSum / completedMinuteWindows;
    fcAvg5 = fcSum / completedMinuteWindows;
    energyAvg5 = energySum / completedMinuteWindows;
    intensityAvg5 = intensitySum / completedMinuteWindows;
}

function getConfirmedAlertState() {

    // No vibra hasta tener 5 minutos reales de datos.
    if (completedMinuteWindows < 5) {
        return 0;
    }

    // Riesgo combinado alto.
    if (brsAvg5 < 25.0 && hsiAvg5 > 75.0) {
        return 5;
    }

    // Riesgo energético sostenido.
    if (energyAvg5 > 0.82) {
        return 4;
    }

    // Estrés de hidratación sostenido.
    if (hsiAvg5 > 82.0) {
        return 3;
    }

    // BRS bajo sostenido.
    if (brsAvg5 < alertThreshold) {
        return 2;
    }

    // Intensidad sostenida alta.
    if (fcAvg5 > 0.92 || intensityAvg5 > 0.88) {
        return 1;
    }

    return 0;
}

    // =========================
    // SETTINGS
    // =========================
    function loadSettings() {

        fcMax = readPropNumber("fcMax", 190.0);
        alertThreshold = readPropNumber("alertThreshold", 32.0);
        sportMode = readPropNumber("sportMode", 0.0).toNumber();
        sensitivity = readPropNumber("sensitivity", 1.0);
        ftp = readPropNumber("ftp", 250.0);
        carbBudgetGrams = readPropNumber("carbBudgetGrams", 220.0);
        heatMode = readPropNumber("heatMode", 1.0).toNumber();
        feedbackMode = readPropNumber("feedbackMode", 0.0).toNumber();

        fcMax = clamp(fcMax, 120.0, 230.0);
        alertThreshold = clamp(alertThreshold, 15.0, 60.0);
        sensitivity = clamp(sensitivity, 0.70, 1.35);
        ftp = clamp(ftp, 80.0, 500.0);
        carbBudgetGrams = clamp(carbBudgetGrams, 80.0, 450.0);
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
    // ADAPTIVE FEEDBACK
    // =========================
    function loadAdaptiveState() {

        try {
            var v = Storage.getValue("adaptiveBias");

            if (v != null) {
                adaptiveBias = v.toFloat();
            }
        } catch(e) {
            adaptiveBias = 0.0;
        }

        adaptiveBias = clamp(adaptiveBias, -0.08, 0.12);
    }

    function updateAdaptiveBiasFromFeedback() {

        if (feedbackMode == 1) {
            adaptiveBias -= 0.00003;
        }
        else if (feedbackMode == 2) {
            adaptiveBias += 0.00005;
        }

        adaptiveBias = clamp(adaptiveBias, -0.08, 0.12);

        try {
            Storage.setValue("adaptiveBias", adaptiveBias);
        } catch(e) {}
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

    function readPower(info) {
        if (info has :currentPower && info.currentPower != null) {
            return info.currentPower.toFloat();
        }

        return null;
    }

    function readEnergyExpenditure(info) {
        if (info has :energyExpenditure && info.energyExpenditure != null) {
            return info.energyExpenditure.toFloat();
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

    function maxF(a, b) {
        if (a > b) {
            return a;
        }

        return b;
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
