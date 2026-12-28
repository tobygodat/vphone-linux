import Foundation
import UniformTypeIdentifiers

/// What Spotlight would show and search for one item.
open class CSSearchableItemAttributeSet: NSObject, @unchecked Sendable {
    open var contentType: String?
    public init(contentType: UTType) { self.contentType = contentType.identifier }
    public init(itemContentType: String) { contentType = itemContentType }

    open var title, displayName, contentDescription, identifier, relatedUniqueIdentifier, weakRelatedUniqueIdentifier, domainIdentifier: String?
    open var path, version, containerTitle, containerDisplayName, containerIdentifier, comment, copyright, kind, creator, information, genre, role, rights: String?
    open var headline, instructions, subject, theme, textContent, accountIdentifier: String?
    open var album, artist, composer, director, producer: String?
    open var city, stateOrProvince, country, postalCode, thoroughfare, subThoroughfare, fullyFormattedAddress, namedLocation: String?
    open var alternateNames, keywords, contentTypeTree, editors, participants, projects, contentSources, contactKeywords, languages, publishers: [String]?
    open var contributors, organizations, performers, authorNames, recipientNames, authorEmailAddresses, recipientEmailAddresses: [String]?
    open var phoneNumbers, emailAddresses: [String]?
    open var contentURL, thumbnailURL, darkThumbnailURL, url: URL?
    open var thumbnailData, htmlContentData: Data?
    open var metadataModificationDate, lastUsedDate, contentCreationDate, contentModificationDate, addedDate, downloadedDate, recordingDate: Date?
    open var startDate, endDate, completionDate, dueDate, timestamp: Date?
    open var importantDates: [Date]?
    open var allDay, rankingHint, supportsPhoneCall, supportsNavigation, duration, rating, playCount, latitude, longitude, altitude: NSNumber?
    open var userCreated, userOwned, userCurated, containerOrder, pageCount, pageWidth, pageHeight, pixelWidth, pixelHeight: NSNumber?
}
