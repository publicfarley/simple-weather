## Product Requirements Document: SimpleWeather

**1. Introduction**
This document outlines the product requirements for SimpleWeather, an iPhone and iPad weather application designed for general users. The app provides current weather conditions, an hourly forecast and a 7-day forecast for the user's current location and saved places, distinguished by its playful design, engaging animations and live weather backgrounds.

**2. Goals**
*   To provide users with accurate and easy-to-understand weather information for their current location.
*   To create a delightful user experience through playful animations and a clean interface.
*   To develop a native iOS application using Swift and SwiftUI, leveraging Apple's WeatherKit for data.

**3. Target Audience**
*   General iPhone and iPad users who need a quick and visually appealing way to check the weather.

**4. Product Features**

    **4.1. Core Functionality**
        *   **Current Weather Display:**
            *   Show current temperature.
            *   Display current weather conditions (e.g., Sunny, Cloudy, Rain, Snow) with corresponding animations.
            *   Show "Feels like" temperature.
            *   Display wind speed and direction.
            *   Show humidity levels.
            *   Display UV index.
            *   Show precipitation chance and amount.
        *   **Hourly Forecast:**
            *   Display the next 12 hours: time, condition icon and temperature.
        *   **7-Day Forecast:**
            *   Display a 7-day forecast, showing:
                *   Day of the week.
                *   High and low temperatures for each day.
                *   A representative icon/animation for the weather condition of each day (e.g., sun for sunny, cloud for cloudy).
        *   **Location Services:**
            *   Automatically detect and display weather for the user's current location.
            *   Request location permission gracefully.
            *   Provide a way for the user to refresh the weather data based on their current location.
        *   **Multiple Locations:**
            *   Allow users to add and remove additional weather locations beyond their current location.
            *   Maintain a persistent list of saved locations in local storage.
            *   Provide individual weather screens for each saved location with the same weather information as the current location screen.
            *   Display the current location weather screen as the default upon app startup.
            *   Enable users to navigate between different location weather screens.
            *   Keep the place on screen when the user returns to the app, and refresh its weather only if it is out of date.
        *   **Multiple Windows (iPad):**
            *   Allow several windows, each showing its own place, with saved places and forecasts shared.
            *   Open a place in a new window from its menu.
            *   Provide menu bar commands and keyboard shortcuts that act on the window in use.

    **4.2. User Interface & User Experience (UI/UX)**
        *   **Playful Design:**
            *   Utilize a bright, friendly color palette.
            *   Employ custom icons and illustrations that are playful and engaging.
        *   **Engaging Animations:**
            *   Weather conditions (current and forecast) will be represented by smooth and delightful animations (e.g., animated raindrops for rain, a shining sun for clear skies, gentle cloud movements).
            *   Transitions between different views or data points should be animated smoothly.
        *   **Live Weather Backgrounds:**
            *   Show the place's current weather, time of day and kind of scenery (coast, mountains, desert, city or prairie) behind the forecast.
            *   Cover clear, partly cloudy, cloudy, fog, haze, drizzle, rain, sun showers, thunderstorms, sleet, flurries, sun flurries, snow and blizzards.
            *   Fade in, and cross-fade when the place or weather changes.
            *   Prepare the scenery of every saved place in advance, so it appears quickly.
            *   Keep the scenery subtle, behind slightly tinted cards with white text.
            *   Provide a screen in About that previews any weather, scenery and hour.
        *   **Simplicity and Clarity:**
            *   The app interface will be intuitive and easy to navigate.
            *   Weather information will be presented clearly and concisely.

    **4.3. Technical Requirements**
        *   **Platform:** iOS and iPadOS (iPad uses a sidebar for locations in regular widths).
        *   **Programming Language & Framework:** Swift & SwiftUI.
        *   **Weather Data Source:** Apple WeatherKit.
            *   Requires appropriate Apple Developer Program membership and configuration for WeatherKit access.
        *   **Location:** Utilize iOS Core Location services.
        *   **Backgrounds:** Metal, with scenery images and the world map stored in the app, so they work offline.

**5. Design and UX Considerations**
*   **Animations:** The core differentiator. Animations should be:
    *   Performant and not drain battery excessively.
    *   Visually appealing and contextually relevant to the weather condition.
    *   Non-intrusive and enhance, not obstruct, information.
    *   Still when Reduce Motion or Low Power Mode is on. Lightning must never strobe.
*   **Accessibility:** Ensure the app is accessible, considering text size, contrast, and VoiceOver support.
*   **Error Handling:**
    *   Clearly communicate when location services are unavailable or denied.
    *   Handle API errors from WeatherKit gracefully (e.g., no network, data unavailable).

**6. Monetization**
*   Not applicable for the initial version.

**7. Future Considerations**
*   Weather alerts/notifications.
*   Customizable units (Celsius/Fahrenheit).
*   Widgets.
*   Apple Watch app.

**8. Success Metrics**
*   User engagement (e.g., daily active users, session length).
*   App Store rating and reviews.
*   User feedback on the design and animations.
