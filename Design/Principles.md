# Principles for a personal library

These questions apply [Apple’s design principles](https://developer.apple.com/design/human-interface-guidelines/design-principles) to Jukebox. They help settle disagreements about a specific interaction.

| Principle | Ask before changing a screen |
| --- | --- |
| Purpose | Is the person choosing, returning or controlling? Can they find that action first? |
| Agency | Can I explore an album without replacing my queue? Can I undo an edit? |
| Responsibility | Which account, device or folder will receive my file, command or history? |
| Familiarity | Does this icon mean the same thing on the next screen? |
| Flexibility | Can the task survive a keyboard, large type, a resized window or a change in input method? |
| Simplicity | Would two words prevent a mistake? “Remove download” identifies what disappears. |
| Craft | Does a cover stay under my finger while data arrives? Can I reverse a drag? |
| Delight | What feels personal here? The release timeline lets people recognize a year by its covers. |

## Choose between competing goals

A smaller player leaves more room to browse. If compacting it hides the only cue that Play affects another room, preserve the destination and give up secondary metadata first. Test by asking someone to predict the result of pressing Play.

Home serves both discovery and return. Give one person a familiar album to find and another an opportunity to rediscover a forgotten one. Judge each against their goal. [Spotify’s discovery research](https://research.atspotify.com/2018/7/understanding-and-evaluating-user-satisfaction-with-music-discovery) is a useful reminder that a skip can accompany a successful search for music to save.

## Share at the smallest useful level

Start with [AppTheme](../App/DesignSystem/AppTheme.swift), then look at another collection. If two screens perform the same interaction, share the control, including its hit area, accessibility and motion. Share arrangements when their structure repeats. Keep actions such as turning a page or editing a queue in the feature that owns them.

[Spotify’s Encore retrospective](https://www.shaunbent.co.uk/blog/encore-design-system-three-years-on/) describes the cost of repeatedly assembling controls from primitives. [GOV.UK’s contribution criteria](https://design-system.service.gov.uk/community/contribution-criteria/) offer a useful test for whether a new shared component has real consumers.
