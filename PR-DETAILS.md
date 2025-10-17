# IoT Smart Contracts for Predictive Maintenance

This PR implements two smart contracts for an industrial IoT predictive maintenance platform:

## 1. Sensor Data Aggregator

The Sensor Data Aggregator contract collects and processes data streams from IoT sensors, performing real-time anomaly detection. Key features include:

- Sensor registration and management
- Data normalization for different sensor types/manufacturers
- Anomaly detection with configurable thresholds
- Anomaly reporting and acknowledgment system
- Historical data access and analysis

## 2. Predictive Analytics Engine

The Predictive Analytics Engine analyzes sensor patterns to predict equipment failures in advance. Key features include:

- Equipment and component registration
- Condition monitoring and scoring
- Failure prediction with confidence scores
- Maintenance recommendation generation
- Maintenance history tracking

## Technical Implementation

Both contracts have been implemented following Clarity best practices:
- Clear data structures with appropriate types
- Comprehensive error handling
- Access control mechanisms
- Efficient data storage and retrieval patterns

The contracts are designed to work together seamlessly while maintaining separation of concerns. The Sensor Data Aggregator focuses on collecting and normalizing data, while the Predictive Analytics Engine focuses on turning that data into actionable maintenance recommendations.

## Testing

All contracts pass the `clarinet check` validation. The implementation provides a solid foundation for industrial predictive maintenance applications with comprehensive data management and analysis capabilities.